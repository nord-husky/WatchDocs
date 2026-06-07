import Combine
import Foundation
import WatchConnectivity

final class WatchDocumentReceiver: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchDocumentReceiver()

    private enum Command {
        static let deleteDocument = "deleteDocument"
        static let deleteDocumentFromPhone = "deleteDocumentFromPhone"
        static let watchAppReady = "watchAppReady"
    }

    @Published private(set) var documents: [DocumentManifest] = []
    @Published private(set) var isLoading = false
    @Published var lastErrorMessage: String?

    private let store = DocumentPackageStore()
    private var hasStarted = false

    private override init() {
        super.init()
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        reload()
        activateIfSupported()
    }

    func reload() {
        isLoading = true
        let store = store
        Task.detached(priority: .userInitiated) {
            do {
                let loaded = try store.loadManifests()
                await MainActor.run {
                    self.isLoading = false
                    self.documents = loaded
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }

    func reloadAfterInstall() {
        let store = store
        Task.detached(priority: .utility) {
            do {
                let loaded = try store.loadManifests()
                await MainActor.run {
                    self.documents = loaded
                }
            } catch {
                await MainActor.run {
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }

    func delete(_ manifest: DocumentManifest) {
        requestPhoneDelete(id: manifest.id)
        deleteDocument(id: manifest.id)
    }

    private func requestPhoneDelete(id: UUID) {
        guard WCSession.isSupported() else { return }

        let session = WCSession.default
        if session.activationState == .notActivated {
            session.delegate = self
            session.activate()
        }

        let message: [String: Any] = [
            "command": Command.deleteDocumentFromPhone,
            "documentID": id.uuidString
        ]

        // sendMessage is immediate when the iPhone app is active. transferUserInfo queues the
        // delete request for later delivery, which is the important path for offline/background use.
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in
                session.transferUserInfo(message)
            }
        } else {
            session.transferUserInfo(message)
        }
    }

    private func deleteDocument(id: UUID) {
        DispatchQueue.main.async {
            self.documents.removeAll { $0.id == id }
        }

        let store = store
        Task.detached(priority: .userInitiated) {
            do {
                try store.deleteDocument(id: id)
                let loaded = try store.loadManifests()
                await MainActor.run {
                    self.documents = loaded
                }
            } catch {
                await MainActor.run {
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }

    func pageURL(for manifest: DocumentManifest, pageIndex: Int) -> URL {
        store.pageURL(documentID: manifest.id, pageIndex: pageIndex)
    }

    private func activateIfSupported() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        if let error {
            DispatchQueue.main.async {
                self.lastErrorMessage = error.localizedDescription
            }
        }
        guard activationState == .activated else { return }
        publishApplicationContext(session)
        notifyPhoneThatWatchAppIsReady(session)
    }

    private func publishApplicationContext(_ session: WCSession = .default) {
        guard session.activationState == .activated else { return }
        do {
            try session.updateApplicationContext([
                "app": "WatchDocs",
                "role": "watchOS",
                "updatedAt": Date().timeIntervalSince1970
            ])
        } catch {
            DispatchQueue.main.async {
                self.lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func notifyPhoneThatWatchAppIsReady(_ session: WCSession = .default) {
        let message: [String: Any] = [
            "command": Command.watchAppReady,
            "watchBundleID": Bundle.main.bundleIdentifier ?? ""
        ]

        // This handshake makes the iPhone app stop relying only on isWatchAppInstalled, which can
        // be stale immediately after a watch app install/reinstall on device.
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in
                session.transferUserInfo(message)
            }
        } else {
            session.transferUserInfo(message)
        }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let store = store
        do {
            _ = try store.installPackage(from: file.fileURL)
            reloadAfterInstall()
        } catch {
            DispatchQueue.main.async {
                self.lastErrorMessage = error.localizedDescription
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleMessage(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handleMessage(userInfo)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard applicationContext["role"] as? String == "iOS" else { return }
    }

    private func handleMessage(_ message: [String: Any]) {
        guard let command = message["command"] as? String else { return }

        switch command {
        case Command.deleteDocument:
            guard let idString = message["documentID"] as? String,
                  let id = UUID(uuidString: idString) else {
                return
            }
            deleteDocument(id: id)
        default:
            break
        }
    }
}
