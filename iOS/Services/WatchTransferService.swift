import Combine
import Foundation
import WatchConnectivity

enum WatchInstallationState: Equatable {
    case unsupported
    case activating
    case noPairedWatch
    case notInstalled
    case installed

    var title: String {
        switch self {
        case .unsupported:
            return "Watch transfer is unavailable on this device."
        case .activating:
            return "Checking Apple Watch..."
        case .noPairedWatch:
            return "No paired Apple Watch found."
        case .notInstalled:
            return "Watch app is not installed."
        case .installed:
            return "Watch app is installed."
        }
    }

    var canTransfer: Bool {
        self == .installed
    }
}

final class WatchTransferService: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchTransferService()

    private enum Command {
        static let deleteDocument = "deleteDocument"
        static let deleteDocumentFromPhone = "deleteDocumentFromPhone"
        static let watchAppReady = "watchAppReady"
    }

    @Published private(set) var installationState: WatchInstallationState = .activating
    @Published private(set) var isCheckingInstallationState = false
    var onStatusChange: ((UUID, TransferStatus, String?) -> Void)?
    var onRemoteDelete: ((UUID) -> Void)?

    private let userDefaults = UserDefaults.standard
    private let watchAppConfirmedInstalledKey = "watchAppConfirmedInstalled"

    private override init() {
        super.init()
        activateIfSupported()
    }

    func transferDocument(record: LocalDocumentRecord, packageURL: URL) throws {
        guard WCSession.isSupported() else {
            throw WatchDocsError.watchUnavailable("WatchConnectivity is not supported on this device.")
        }

        let session = WCSession.default
        if session.activationState == .notActivated {
            session.delegate = self
            session.activate()
        }

        guard session.isPaired else {
            throw WatchDocsError.watchUnavailable("No Apple Watch is paired with this iPhone.")
        }
        guard canCommunicateWithCounterpart(session) else {
            throw WatchDocsError.watchUnavailable(Self.installInstructions)
        }
        guard FileManager.default.fileExists(atPath: packageURL.path) else {
            throw WatchDocsError.invalidPackage
        }

        // transferFile is queued by the system. The Watch does not need to be reachable at this
        // exact moment, so the UI reports Queued until didFinish confirms success or failure.
        _ = session.transferFile(packageURL, metadata: [
            "documentID": record.id.uuidString,
            "title": record.title,
            "sourceType": record.sourceType?.rawValue ?? ""
        ])
    }

    func deleteDocumentFromWatch(id: UUID) {
        guard WCSession.isSupported() else { return }

        let session = WCSession.default
        if session.activationState == .notActivated {
            session.delegate = self
            session.activate()
        }

        guard session.isPaired, canCommunicateWithCounterpart(session) else { return }

        let message: [String: Any] = [
            "command": Command.deleteDocument,
            "documentID": id.uuidString
        ]

        // sendMessage is immediate when the watch app is reachable. transferUserInfo is queued
        // by the system, which is better for delete sync when the watch app is backgrounded.
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in
                session.transferUserInfo(message)
            }
        } else {
            session.transferUserInfo(message)
        }
    }

    func refreshInstallationState() {
        setCheckingInstallationState(true)

        guard WCSession.isSupported() else {
            setInstallationState(.unsupported)
            setCheckingInstallationState(false)
            return
        }

        let session = WCSession.default
        if session.activationState == .notActivated {
            session.delegate = self
            session.activate()
            setInstallationState(.activating)
            return
        }

        updateInstallationState(from: session)
    }

    private func activateIfSupported() {
        guard WCSession.isSupported() else {
            setInstallationState(.unsupported)
            return
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func updateInstallationState(from session: WCSession) {
        defer {
            if session.activationState == .activated {
                setCheckingInstallationState(false)
            }
        }

        guard session.activationState == .activated else {
            setInstallationState(.activating)
            return
        }

        if !session.isPaired {
            clearConfirmedInstalled()
            setInstallationState(.noPairedWatch)
        } else if session.isWatchAppInstalled || session.isReachable {
            markConfirmedInstalled()
            setInstallationState(.installed)
        } else {
            clearConfirmedInstalled()
            setInstallationState(.notInstalled)
        }
    }

    private func markConfirmedInstalled() {
        userDefaults.set(true, forKey: watchAppConfirmedInstalledKey)
    }

    private func clearConfirmedInstalled() {
        userDefaults.removeObject(forKey: watchAppConfirmedInstalledKey)
    }

    private func setInstallationState(_ state: WatchInstallationState) {
        DispatchQueue.main.async {
            self.installationState = state
        }
    }

    private func setCheckingInstallationState(_ isChecking: Bool) {
        DispatchQueue.main.async {
            self.isCheckingInstallationState = isChecking
        }
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        updateInstallationState(from: session)
        publishApplicationContext(session)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        updateInstallationState(from: session)
    }

    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        updateInstallationState(from: session)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        updateInstallationState(from: session)
        publishApplicationContext(session)
    }

    private func publishApplicationContext(_ session: WCSession = .default) {
        guard session.activationState == .activated else { return }
        guard canCommunicateWithCounterpart(session) else { return }
        do {
            try session.updateApplicationContext([
                "app": "WatchDocs",
                "role": "iOS",
                "updatedAt": Date().timeIntervalSince1970
            ])
        } catch {}
    }

    private func canCommunicateWithCounterpart(_ session: WCSession) -> Bool {
        session.isWatchAppInstalled || session.isReachable
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard let idString = fileTransfer.file.metadata?["documentID"] as? String,
              let documentID = UUID(uuidString: idString) else {
            return
        }

        if let error {
            onStatusChange?(documentID, .failed, error.localizedDescription)
        } else {
            onStatusChange?(documentID, .sent, nil)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleMessage(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handleMessage(userInfo)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if applicationContext["role"] as? String == "watchOS" {
            markConfirmedInstalled()
            DispatchQueue.main.async {
                self.installationState = .installed
                self.isCheckingInstallationState = false
            }
        }
    }

    private func handleMessage(_ message: [String: Any]) {
        guard let command = message["command"] as? String else { return }

        switch command {
        case Command.watchAppReady:
            markConfirmedInstalled()
            DispatchQueue.main.async {
                self.installationState = .installed
                self.isCheckingInstallationState = false
            }
        case Command.deleteDocumentFromPhone:
            guard let idString = message["documentID"] as? String,
                  let id = UUID(uuidString: idString) else {
                return
            }
            onRemoteDelete?(id)
        default:
            break
        }
    }

    static let installInstructions = """
    The Watch app is not installed. Open the Apple Watch app on this iPhone, go to My Watch, scroll to Available Apps, and tap Install next to WatchDocs.
    """
}
