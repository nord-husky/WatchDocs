import Foundation

enum TransferStatus: String, Codable, Hashable {
    case notPrepared = "Not prepared"
    case ready = "Ready"
    case queued = "Queued"
    case sent = "Sent"
    case failed = "Failed"
}

struct LocalDocumentRecord: Codable, Identifiable, Hashable {
    let id: UUID
    var title: String
    var sourceType: SourceType?
    var pageCount: Int?
    var status: TransferStatus
    var originalFileName: String
    var storedOriginalFileName: String?
    var packageFileName: String?
    var packageSizeBytes: Int64?
    var errorMessage: String?
    var createdAt: Date
}

struct PreparedDocument {
    var manifest: DocumentManifest
    var storedOriginalFileName: String
    var packageFileName: String
    var packageSizeBytes: Int64
}
