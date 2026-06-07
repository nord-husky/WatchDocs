import Foundation
import PDFKit
import UniformTypeIdentifiers

struct DocumentPreparationService {
    private let fileManager = FileManager.default

    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var originalsDirectory: URL {
        documentsURL.appendingPathComponent("original_documents", isDirectory: true)
    }

    private var packagesDirectory: URL {
        documentsURL.appendingPathComponent("watch_packages", isDirectory: true)
    }

    func prepareDocument(from importedURL: URL, documentID: UUID) async throws -> PreparedDocument {
        let sourceType = try sourceType(for: importedURL)
        let storedOriginalURL = try copyImportedFileToSandbox(importedURL, documentID: documentID)

        let pdfURL: URL
        switch sourceType {
        case .pdf:
            pdfURL = storedOriginalURL
        case .docx:
            pdfURL = try await createPDF(fromDOCX: storedOriginalURL, documentID: documentID)
        }

        let packageDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("watchdoc-package-\(documentID.uuidString)", isDirectory: true)
        if fileManager.fileExists(atPath: packageDirectory.path) {
            try fileManager.removeItem(at: packageDirectory)
        }
        try fileManager.createDirectory(
            at: packageDirectory.appendingPathComponent("pages", isDirectory: true),
            withIntermediateDirectories: true
        )

        let title = importedURL.deletingPathExtension().lastPathComponent
        let pageCount = try await PDFPageRenderer.renderPages(
            from: pdfURL,
            to: packageDirectory.appendingPathComponent("pages", isDirectory: true)
        )

        let manifest = DocumentManifest(
            id: documentID,
            title: title,
            sourceFileName: importedURL.lastPathComponent,
            sourceType: sourceType,
            viewerType: .imagePages,
            pageCount: pageCount,
            createdAt: Date()
        )

        let manifestData = try JSONEncoder.watchDocs.encode(manifest)
        try manifestData.write(to: packageDirectory.appendingPathComponent("manifest.json"), options: [.atomic])

        try fileManager.createDirectory(at: packagesDirectory, withIntermediateDirectories: true)
        let packageFileName = "\(documentID.uuidString).watchdoc.zip"
        let packageURL = packagesDirectory.appendingPathComponent(packageFileName)
        if fileManager.fileExists(atPath: packageURL.path) {
            try fileManager.removeItem(at: packageURL)
        }
        try MiniZipArchive.createArchive(fromDirectory: packageDirectory, destinationURL: packageURL)
        try? fileManager.removeItem(at: packageDirectory)
        let packageValues = try packageURL.resourceValues(forKeys: [.fileSizeKey])

        return PreparedDocument(
            manifest: manifest,
            storedOriginalFileName: storedOriginalURL.lastPathComponent,
            packageFileName: packageFileName,
            packageSizeBytes: Int64(packageValues.fileSize ?? 0)
        )
    }

    private func sourceType(for url: URL) throws -> SourceType {
        let pathExtension = url.pathExtension.lowercased()
        if pathExtension == "pdf" { return .pdf }
        if pathExtension == "docx" { return .docx }

        if let type = UTType(filenameExtension: pathExtension) {
            if type.conforms(to: .pdf) { return .pdf }
            if type.identifier == "org.openxmlformats.wordprocessingml.document" { return .docx }
        }
        throw WatchDocsError.unsupportedFileType
    }

    private func copyImportedFileToSandbox(_ importedURL: URL, documentID: UUID) throws -> URL {
        // Imported files may live outside the app sandbox. The security-scoped access must wrap
        // every read from the external URL, including metadata reads and the copy itself.
        let didAccess = importedURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                importedURL.stopAccessingSecurityScopedResource()
            }
        }

        let values = try importedURL.resourceValues(forKeys: [.fileSizeKey])
        if let fileSize = values.fileSize, Int64(fileSize) > WatchDocsConstants.maxInputFileSizeBytes {
            throw WatchDocsError.inputFileTooLarge(limitMB: WatchDocsConstants.maxInputFileSizeMB)
        }

        try fileManager.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
        let destination = originalsDirectory
            .appendingPathComponent("\(documentID.uuidString)-\(importedURL.lastPathComponent)")
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: importedURL, options: [], error: &coordinationError) { readableURL in
            do {
                try fileManager.copyItem(at: readableURL, to: destination)
            } catch {
                copyError = error
            }
        }

        if let coordinationError {
            throw coordinationError
        }
        if let copyError {
            throw copyError
        }

        return destination
    }

    private func createPDF(fromDOCX docxURL: URL, documentID: UUID) async throws -> URL {
        // DOCX files are treated as Office Open XML packages. The watch viewer works with
        // page images, so this conversion extracts readable paragraph text, flattens tables
        // into text flow, and ignores images or advanced styling.
        let text = try DOCXTextExtractor.extractText(from: docxURL)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WatchDocsError.docxConversionFailed
        }
        let pdfData = try await Task.detached(priority: .userInitiated) {
            try DOCXPDFRenderer.renderPDF(fromPlainText: text)
        }.value

        let generatedDirectory = documentsURL.appendingPathComponent("generated_pdfs", isDirectory: true)
        try fileManager.createDirectory(at: generatedDirectory, withIntermediateDirectories: true)
        let pdfURL = generatedDirectory.appendingPathComponent("\(documentID.uuidString).pdf")
        try pdfData.write(to: pdfURL, options: [.atomic])
        return pdfURL
    }
}
