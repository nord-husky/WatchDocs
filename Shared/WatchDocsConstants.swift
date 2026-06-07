import Foundation

enum WatchDocsConstants {
    static let maxFilesOnWatch = 20
    static let maxPDFPages = 50
    static let maxInputFileSizeMB = 25
    static let jpegQuality = 0.68
    static let maxRenderedPageWidth = 520.0

    static var maxInputFileSizeBytes: Int64 {
        Int64(maxInputFileSizeMB) * 1024 * 1024
    }
}

enum WatchDocsError: LocalizedError {
    case unsupportedFileType
    case cannotAccessSecurityScopedFile
    case inputFileTooLarge(limitMB: Int)
    case tooManyPages(limit: Int)
    case cannotParsePDF
    case renderingFailed(page: Int)
    case missingDOCXDocumentXML
    case docxConversionFailed
    case invalidPackage
    case watchUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFileType:
            return "Unsupported file type. Please choose a PDF or DOCX file."
        case .cannotAccessSecurityScopedFile:
            return "The selected file could not be accessed."
        case .inputFileTooLarge(let limitMB):
            return "The file is larger than the \(limitMB) MB limit."
        case .tooManyPages(let limit):
            return "This document has more than \(limit) pages."
        case .cannotParsePDF:
            return "The PDF could not be opened."
        case .renderingFailed(let page):
            return "Page \(page) could not be rendered."
        case .missingDOCXDocumentXML:
            return "The DOCX file does not contain word/document.xml."
        case .docxConversionFailed:
            return "The DOCX file could not be converted."
        case .invalidPackage:
            return "The transferred document package is invalid."
        case .watchUnavailable(let reason):
            return reason
        }
    }
}
