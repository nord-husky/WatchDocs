import CoreText
import Foundation
import UIKit

enum DOCXPDFRenderer {
    private static let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let pageInsets = UIEdgeInsets(top: 48, left: 44, bottom: 48, right: 44)

    static func renderPDF(fromPlainText text: String) throws -> Data {
        let attributedText = makeAttributedText(fromPlainText: text)
        guard attributedText.length > 0 else {
            throw WatchDocsError.docxConversionFailed
        }

        let contentRect = pageBounds.inset(by: pageInsets)
        let path = CGPath(rect: coreTextRect(for: contentRect), transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText as CFAttributedString)
        let ranges = try paginate(attributedText: attributedText, framesetter: framesetter, path: path)

        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { context in
            for range in ranges {
                context.beginPage()
                UIColor.white.setFill()
                context.fill(pageBounds)

                let cgContext = context.cgContext
                cgContext.saveGState()
                cgContext.textMatrix = .identity
                cgContext.translateBy(x: 0, y: pageBounds.height)
                cgContext.scaleBy(x: 1, y: -1)

                let frame = CTFramesetterCreateFrame(framesetter, range, path, nil)
                CTFrameDraw(frame, cgContext)
                cgContext.restoreGState()
            }
        }
    }

    private static func makeAttributedText(fromPlainText text: String) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 3
        paragraphStyle.paragraphSpacing = 9
        paragraphStyle.lineBreakMode = .byWordWrapping

        let normalizedText = text
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        return NSAttributedString(
            string: normalizedText,
            attributes: [
                .font: UIFont.systemFont(ofSize: 15),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraphStyle
            ]
        )
    }

    private static func paginate(
        attributedText: NSAttributedString,
        framesetter: CTFramesetter,
        path: CGPath
    ) throws -> [CFRange] {
        var ranges: [CFRange] = []
        var currentLocation = 0

        while currentLocation < attributedText.length {
            if ranges.count >= WatchDocsConstants.maxPDFPages {
                throw WatchDocsError.tooManyPages(limit: WatchDocsConstants.maxPDFPages)
            }

            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: currentLocation, length: 0),
                path,
                nil
            )
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            guard visibleRange.length > 0 else {
                throw WatchDocsError.docxConversionFailed
            }

            ranges.append(CFRange(location: currentLocation, length: visibleRange.length))
            currentLocation += visibleRange.length
        }

        return ranges
    }

    private static func coreTextRect(for rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX,
            y: pageBounds.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}
