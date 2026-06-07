import Foundation

struct DocumentManifest: Codable, Identifiable, Hashable {
    let id: UUID
    var title: String
    var sourceFileName: String
    var sourceType: SourceType
    var viewerType: ViewerType
    var pageCount: Int
    var createdAt: Date
}

enum SourceType: String, Codable, Hashable {
    case pdf
    case docx
}

enum ViewerType: String, Codable, Hashable {
    case imagePages
}

