import Foundation
import Combine

@MainActor
final class IPhoneDocumentLibrary: ObservableObject {
    @Published var records: [LocalDocumentRecord] = []
    @Published var isImporting = false
    @Published var lastErrorMessage: String?

    private let fileManager = FileManager.default
    private let preparationService = DocumentPreparationService()
    private let transferService = WatchTransferService.shared

    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var indexURL: URL {
        documentsURL.appendingPathComponent("iphone_documents_index.json")
    }

    var packagesDirectory: URL {
        documentsURL.appendingPathComponent("watch_packages", isDirectory: true)
    }

    init() {
        load()
        transferService.onStatusChange = { [weak self] documentID, status, message in
            Task { @MainActor in
                self?.updateTransferStatus(documentID: documentID, status: status, message: message)
            }
        }
        transferService.onRemoteDelete = { [weak self] documentID in
            Task { @MainActor in
                self?.deleteLocalDocument(id: documentID)
            }
        }
    }

    func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder.watchDocs.decode([LocalDocumentRecord].self, from: data) else {
            records = []
            return
        }
        records = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            isImporting = true
            defer { isImporting = false }

            for url in urls {
                guard records.count < WatchDocsConstants.maxFilesOnWatch else {
                    lastErrorMessage = "You can keep up to \(WatchDocsConstants.maxFilesOnWatch) documents on Apple Watch."
                    break
                }

                let documentID = UUID()
                let placeholder = LocalDocumentRecord(
                    id: documentID,
                    title: url.deletingPathExtension().lastPathComponent,
                    sourceType: nil,
                    pageCount: nil,
                    status: .notPrepared,
                    originalFileName: url.lastPathComponent,
                    storedOriginalFileName: nil,
                    packageFileName: nil,
                    packageSizeBytes: nil,
                    errorMessage: nil,
                    createdAt: Date()
                )
                records.insert(placeholder, at: 0)
                save()

                do {
                    let prepared = try await preparationService.prepareDocument(from: url, documentID: documentID)
                    updatePreparedDocument(prepared)
                } catch {
                    updateTransferStatus(
                        documentID: documentID,
                        status: .failed,
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    func sendToWatch(_ record: LocalDocumentRecord) {
        guard record.status == .ready else {
            return
        }

        guard let packageFileName = record.packageFileName else {
            updateTransferStatus(documentID: record.id, status: .failed, message: "Document is not prepared yet.")
            return
        }

        let packageURL = packagesDirectory.appendingPathComponent(packageFileName)
        do {
            try transferService.transferDocument(record: record, packageURL: packageURL)
            updateTransferStatus(documentID: record.id, status: .queued, message: nil)
        } catch {
            updateTransferStatus(documentID: record.id, status: .failed, message: error.localizedDescription)
        }
    }

    func delete(_ record: LocalDocumentRecord) {
        transferService.deleteDocumentFromWatch(id: record.id)
        deleteLocalDocument(id: record.id)
    }

    private func deleteLocalDocument(id: UUID) {
        guard let record = records.first(where: { $0.id == id }) else { return }
        if let packageFileName = record.packageFileName {
            try? fileManager.removeItem(at: packagesDirectory.appendingPathComponent(packageFileName))
        }
        if let storedOriginalFileName = record.storedOriginalFileName {
            let originalsDirectory = documentsURL.appendingPathComponent("original_documents", isDirectory: true)
            try? fileManager.removeItem(at: originalsDirectory.appendingPathComponent(storedOriginalFileName))
        }
        records.removeAll { $0.id == record.id }
        save()
    }

    private func updatePreparedDocument(_ prepared: PreparedDocument) {
        guard let index = records.firstIndex(where: { $0.id == prepared.manifest.id }) else { return }
        records[index].title = prepared.manifest.title
        records[index].sourceType = prepared.manifest.sourceType
        records[index].pageCount = prepared.manifest.pageCount
        records[index].status = .ready
        records[index].storedOriginalFileName = prepared.storedOriginalFileName
        records[index].packageFileName = prepared.packageFileName
        records[index].packageSizeBytes = prepared.packageSizeBytes
        records[index].errorMessage = nil
        save()
    }

    private func updateTransferStatus(documentID: UUID, status: TransferStatus, message: String?) {
        guard let index = records.firstIndex(where: { $0.id == documentID }) else { return }
        records[index].status = status
        records[index].errorMessage = message
        lastErrorMessage = message
        save()
    }

    private func save() {
        do {
            try fileManager.createDirectory(at: documentsURL, withIntermediateDirectories: true)
            let data = try JSONEncoder.watchDocs.encode(records)
            try data.write(to: indexURL, options: [.atomic])
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
}
