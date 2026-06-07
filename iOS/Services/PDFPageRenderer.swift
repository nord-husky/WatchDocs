import Foundation
import PDFKit
import UIKit

enum PDFPageRenderer {
    static func renderPages(from pdfURL: URL, to pagesDirectory: URL) async throws -> Int {
        try await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: pdfURL) else {
                throw WatchDocsError.cannotParsePDF
            }
            guard document.pageCount <= WatchDocsConstants.maxPDFPages else {
                throw WatchDocsError.tooManyPages(limit: WatchDocsConstants.maxPDFPages)
            }
            guard document.pageCount > 0 else {
                throw WatchDocsError.cannotParsePDF
            }

            let fileManager = FileManager.default
            try fileManager.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)

            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else {
                    throw WatchDocsError.renderingFailed(page: index + 1)
                }
                let image = cropWhiteMargins(from: render(page: page))
                guard let jpegData = image.jpegData(compressionQuality: WatchDocsConstants.jpegQuality) else {
                    throw WatchDocsError.renderingFailed(page: index + 1)
                }
                let fileName = String(format: "page_%03d.jpg", index + 1)
                try jpegData.write(to: pagesDirectory.appendingPathComponent(fileName), options: [.atomic])
            }

            return document.pageCount
        }.value
    }

    private static func render(page: PDFPage) -> UIImage {
        let bounds = page.bounds(for: .cropBox)
        let scale = min(WatchDocsConstants.maxRenderedPageWidth / bounds.width, 1.0)
        let targetSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        return UIGraphicsImageRenderer(size: targetSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: 0, y: targetSize.height)
            context.cgContext.scaleBy(x: scale, y: -scale)
            context.cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
            page.draw(with: .cropBox, to: context.cgContext)
            context.cgContext.restoreGState()
        }
    }

    private static func cropWhiteMargins(from image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage,
              let dataProvider = cgImage.dataProvider,
              let data = dataProvider.data,
              let bytes = CFDataGetBytePtr(data) else {
            return image
        }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = cgImage.bytesPerRow
        let bytesPerPixel = max(1, cgImage.bitsPerPixel / 8)
        let whiteThreshold = 246
        let sampleStep = 2

        var minX = width
        var minY = height
        var maxX = 0
        var maxY = 0

        // This trims scanner/PDF page whitespace on iPhone before transfer. The Watch only
        // receives already-cropped JPEGs, which improves readability and reduces transfer size.
        for y in stride(from: 0, to: height, by: sampleStep) {
            for x in stride(from: 0, to: width, by: sampleStep) {
                let offset = y * bytesPerRow + x * bytesPerPixel
                let red = Int(bytes[offset])
                let green = bytesPerPixel > 1 ? Int(bytes[offset + 1]) : red
                let blue = bytesPerPixel > 2 ? Int(bytes[offset + 2]) : red
                if red < whiteThreshold || green < whiteThreshold || blue < whiteThreshold {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }

        guard minX < maxX, minY < maxY else {
            return image
        }

        let padding = 10
        let cropRect = CGRect(
            x: max(0, minX - padding),
            y: max(0, minY - padding),
            width: min(width - max(0, minX - padding), maxX - minX + padding * 2),
            height: min(height - max(0, minY - padding), maxY - minY + padding * 2)
        ).integral

        guard let cropped = cgImage.cropping(to: cropRect) else {
            return image
        }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }
}
