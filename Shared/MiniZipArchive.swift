import Foundation
import zlib

enum MiniZipArchive {
    // Small ZIP implementation tailored to WatchDocs packages and basic DOCX extraction.
    // It supports stored entries for packages and deflated entries for DOCX text reads.
    struct Entry {
        var name: String
        var data: Data
    }

    private struct DirectoryEntry {
        var name: String
        var compressionMethod: UInt16
        var compressedSize: UInt32
        var uncompressedSize: UInt32
        var localHeaderOffset: UInt32
    }

    static func createArchive(entries: [Entry], destinationURL: URL) throws {
        var archive = Data()
        var centralDirectory = Data()
        var localHeaders: [(entry: Entry, crc: UInt32, offset: UInt32)] = []

        for entry in entries {
            let offset = UInt32(archive.count)
            let nameData = Data(entry.name.utf8)
            let crc = entry.data.withUnsafeBytes { buffer -> UInt32 in
                guard let baseAddress = buffer.bindMemory(to: Bytef.self).baseAddress else {
                    return UInt32(crc32(0, nil, 0))
                }
                return UInt32(crc32(0, baseAddress, uInt(entry.data.count)))
            }

            archive.appendUInt32LE(0x04034b50)
            archive.appendUInt16LE(20)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt32LE(crc)
            archive.appendUInt32LE(UInt32(entry.data.count))
            archive.appendUInt32LE(UInt32(entry.data.count))
            archive.appendUInt16LE(UInt16(nameData.count))
            archive.appendUInt16LE(0)
            archive.append(nameData)
            archive.append(entry.data)
            localHeaders.append((entry, crc, offset))
        }

        let centralDirectoryOffset = UInt32(archive.count)
        for item in localHeaders {
            let nameData = Data(item.entry.name.utf8)
            centralDirectory.appendUInt32LE(0x02014b50)
            centralDirectory.appendUInt16LE(20)
            centralDirectory.appendUInt16LE(20)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt32LE(item.crc)
            centralDirectory.appendUInt32LE(UInt32(item.entry.data.count))
            centralDirectory.appendUInt32LE(UInt32(item.entry.data.count))
            centralDirectory.appendUInt16LE(UInt16(nameData.count))
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt32LE(0)
            centralDirectory.appendUInt32LE(item.offset)
            centralDirectory.append(nameData)
        }

        archive.append(centralDirectory)
        archive.appendUInt32LE(0x06054b50)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(UInt16(entries.count))
        archive.appendUInt16LE(UInt16(entries.count))
        archive.appendUInt32LE(UInt32(centralDirectory.count))
        archive.appendUInt32LE(centralDirectoryOffset)
        archive.appendUInt16LE(0)

        try archive.write(to: destinationURL, options: [.atomic])
    }

    static func createArchive(fromDirectory directoryURL: URL, destinationURL: URL) throws {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw WatchDocsError.invalidPackage
        }

        var entries: [Entry] = []
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let relativePath = fileURL.path.replacingOccurrences(of: directoryURL.path + "/", with: "")
            entries.append(Entry(name: relativePath, data: try Data(contentsOf: fileURL)))
        }

        try createArchive(entries: entries.sorted { $0.name < $1.name }, destinationURL: destinationURL)
    }

    static func entryData(named targetName: String, in archiveURL: URL) throws -> Data {
        let archive = try Data(contentsOf: archiveURL)
        let entries = try centralDirectoryEntries(in: archive)
        guard let entry = entries.first(where: { $0.name == targetName }) else {
            throw WatchDocsError.missingDOCXDocumentXML
        }
        return try data(for: entry, in: archive)
    }

    static func extractArchive(_ archiveURL: URL, to destinationDirectory: URL) throws {
        let archive = try Data(contentsOf: archiveURL)
        let entries = try centralDirectoryEntries(in: archive)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        for entry in entries {
            guard !entry.name.hasPrefix("/"), !entry.name.contains("../") else { continue }
            if entry.name.hasSuffix("/") { continue }
            let outputURL = destinationDirectory.appendingPathComponent(entry.name)
            try fileManager.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data(for: entry, in: archive).write(to: outputURL, options: [.atomic])
        }
    }

    private static func centralDirectoryEntries(in archive: Data) throws -> [DirectoryEntry] {
        guard let eocdOffset = findEndOfCentralDirectory(in: archive) else {
            throw WatchDocsError.invalidPackage
        }

        let entryCount = Int(archive.uint16LE(at: eocdOffset + 10))
        let centralDirectoryOffset = Int(archive.uint32LE(at: eocdOffset + 16))
        var offset = centralDirectoryOffset
        var entries: [DirectoryEntry] = []

        for _ in 0..<entryCount {
            guard archive.uint32LE(at: offset) == 0x02014b50 else {
                throw WatchDocsError.invalidPackage
            }
            let compressionMethod = archive.uint16LE(at: offset + 10)
            let compressedSize = archive.uint32LE(at: offset + 20)
            let uncompressedSize = archive.uint32LE(at: offset + 24)
            let nameLength = Int(archive.uint16LE(at: offset + 28))
            let extraLength = Int(archive.uint16LE(at: offset + 30))
            let commentLength = Int(archive.uint16LE(at: offset + 32))
            let localHeaderOffset = archive.uint32LE(at: offset + 42)
            let nameStart = offset + 46
            let nameData = archive.subdata(in: nameStart..<(nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8) ?? ""

            entries.append(DirectoryEntry(
                name: name,
                compressionMethod: compressionMethod,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            ))
            offset = nameStart + nameLength + extraLength + commentLength
        }

        return entries
    }

    private static func data(for entry: DirectoryEntry, in archive: Data) throws -> Data {
        let localOffset = Int(entry.localHeaderOffset)
        guard archive.uint32LE(at: localOffset) == 0x04034b50 else {
            throw WatchDocsError.invalidPackage
        }
        let nameLength = Int(archive.uint16LE(at: localOffset + 26))
        let extraLength = Int(archive.uint16LE(at: localOffset + 28))
        let dataStart = localOffset + 30 + nameLength + extraLength
        let dataEnd = dataStart + Int(entry.compressedSize)
        let compressedData = archive.subdata(in: dataStart..<dataEnd)

        switch entry.compressionMethod {
        case 0:
            return compressedData
        case 8:
            return try inflateRawDeflate(compressedData, uncompressedSize: Int(entry.uncompressedSize))
        default:
            throw WatchDocsError.invalidPackage
        }
    }

    private static func inflateRawDeflate(_ data: Data, uncompressedSize: Int) throws -> Data {
        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw WatchDocsError.invalidPackage
        }
        defer { inflateEnd(&stream) }

        var output = Data(count: uncompressedSize)
        let status: Int32 = output.withUnsafeMutableBytes { outputBuffer in
            data.withUnsafeBytes { inputBuffer in
                guard let outputBase = outputBuffer.bindMemory(to: Bytef.self).baseAddress,
                      let inputBase = inputBuffer.bindMemory(to: Bytef.self).baseAddress else {
                    return Z_STREAM_ERROR
                }
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inputBase)
                stream.avail_in = uInt(data.count)
                stream.next_out = outputBase
                stream.avail_out = uInt(uncompressedSize)
                return inflate(&stream, Z_FINISH)
            }
        }

        guard status == Z_STREAM_END else {
            throw WatchDocsError.invalidPackage
        }
        return output
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        let minimumSize = 22
        guard data.count >= minimumSize else { return nil }
        let lowerBound = max(0, data.count - 65_557)
        var offset = data.count - minimumSize
        while offset >= lowerBound {
            if data.uint32LE(at: offset) == 0x06054b50 {
                return offset
            }
            offset -= 1
        }
        return nil
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 24) & 0xff))
    }

    func uint16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func uint32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
        | (UInt32(self[offset + 1]) << 8)
        | (UInt32(self[offset + 2]) << 16)
        | (UInt32(self[offset + 3]) << 24)
    }
}
