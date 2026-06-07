import Foundation

struct DocumentPackageStore {
    let rootURL: URL

    init(rootURL: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        self.rootURL = rootURL
    }

    var watchDocumentsDirectory: URL {
        rootURL.appendingPathComponent("watch_documents", isDirectory: true)
    }

    func documentDirectory(for id: UUID) -> URL {
        watchDocumentsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func manifestURL(for id: UUID) -> URL {
        documentDirectory(for: id).appendingPathComponent("manifest.json")
    }

    func pageURL(documentID: UUID, pageIndex: Int) -> URL {
        let fileName = String(format: "page_%03d.jpg", pageIndex + 1)
        return documentDirectory(for: documentID)
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    func loadManifests() throws -> [DocumentManifest] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: watchDocumentsDirectory.path) else { return [] }
        let directories = try fileManager.contentsOfDirectory(
            at: watchDocumentsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        return directories.compactMap { directory in
            let manifestURL = directory.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL) else { return nil }
            return try? JSONDecoder.watchDocs.decode(DocumentManifest.self, from: data)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    func deleteDocument(id: UUID) throws {
        let directory = documentDirectory(for: id)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func installPackage(from archiveURL: URL) throws -> DocumentManifest {
        let fileManager = FileManager.default
        let temporaryDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("watchdoc-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temporaryDirectory) }

        try MiniZipArchive.extractArchive(archiveURL, to: temporaryDirectory)

        let manifestURL = temporaryDirectory.appendingPathComponent("manifest.json")
        let manifest = try JSONDecoder.watchDocs.decode(
            DocumentManifest.self,
            from: try Data(contentsOf: manifestURL)
        )

        let destination = documentDirectory(for: manifest.id)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.createDirectory(at: watchDocumentsDirectory, withIntermediateDirectories: true)
        try fileManager.moveItem(at: temporaryDirectory, to: destination)
        return manifest
    }
}

extension JSONEncoder {
    static var watchDocs: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var watchDocs: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

