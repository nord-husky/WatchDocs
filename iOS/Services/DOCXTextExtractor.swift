import Foundation

enum DOCXTextExtractor {
    static func extractText(from docxURL: URL) throws -> String {
        let xmlData = try MiniZipArchive.entryData(named: "word/document.xml", in: docxURL)
        let parser = XMLParser(data: xmlData)
        let delegate = DOCXDocumentXMLDelegate()
        parser.delegate = delegate

        guard parser.parse() else {
            throw WatchDocsError.docxConversionFailed
        }
        return delegate.text
    }
}

private final class DOCXDocumentXMLDelegate: NSObject, XMLParserDelegate {
    private var buffer = ""
    private var isReadingText = false

    var text: String {
        buffer
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let normalized = elementName.lowercased()
        // WordprocessingML stores visible text in w:t nodes and paragraph boundaries in w:p.
        // This parser keeps only the readable text stream used by the generated watch pages.
        if normalized == "w:t" || normalized == "t" {
            isReadingText = true
        } else if normalized == "w:tab" || normalized == "tab" {
            buffer.append("\t")
        } else if normalized == "w:br" || normalized == "br" {
            buffer.append("\n")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isReadingText {
            buffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let normalized = elementName.lowercased()
        if normalized == "w:t" || normalized == "t" {
            isReadingText = false
        } else if normalized == "w:p" || normalized == "p" {
            buffer.append("\n")
        }
    }
}
