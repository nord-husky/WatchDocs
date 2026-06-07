import Foundation

enum DOCXHTMLBuilder {
    static func html(fromPlainText text: String) -> String {
        let paragraphs = text
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { "<p>\(escapeHTML($0))</p>" }
            .joined(separator: "\n")

        return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            body {
              font: -apple-system-body;
              margin: 40px;
              color: #111111;
              background: #ffffff;
              line-height: 1.45;
            }
            p { margin: 0 0 14px; }
          </style>
        </head>
        <body>
          \(paragraphs)
        </body>
        </html>
        """
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

