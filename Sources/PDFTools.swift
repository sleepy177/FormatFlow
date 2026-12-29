import UIKit
import PDFKit
enum PDFTools {
    static func imagesToPDF(_ images: [UIImage], destination: URL) throws {
        guard !images.isEmpty else { throw Engine.Failure.unsupported }
        let bounds = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: destination) { context in
            for image in images {
                context.beginPage()
                let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
                let w = image.size.width * scale, h = image.size.height * scale
                image.draw(in: CGRect(x: (bounds.width-w)/2, y: (bounds.height-h)/2, width: w, height: h))
            }
        }
    }
    static func merge(_ sources: [URL], destination: URL) throws {
        let output = PDFDocument()
        for url in sources {
            guard let document = PDFDocument(url: url), !document.isLocked else { throw Engine.Failure.unsupported }
            for i in 0..<document.pageCount {
                guard let page = document.page(at: i)?.copy() as? PDFPage else { throw Engine.Failure.unsupported }
                output.insert(page, at: output.pageCount)
            }
        }
        guard output.pageCount > 0, output.write(to: destination) else { throw Engine.Failure.unsupported }
    }
    static func extract(_ source: URL, pages: [Int], destination: URL) throws {
        guard let document = PDFDocument(url: source), !document.isLocked else { throw Engine.Failure.unsupported }
        let output = PDFDocument()
        for i in pages {
            guard i >= 0, i < document.pageCount, let page = document.page(at: i)?.copy() as? PDFPage else { throw Engine.Failure.unsupported }
            output.insert(page, at: output.pageCount)
        }
        guard output.pageCount > 0, output.write(to: destination) else { throw Engine.Failure.unsupported }
    }
}
