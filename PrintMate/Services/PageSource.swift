import AppKit
import CoreText
import PDFKit
import UniformTypeIdentifiers

/// The pages of one document, always held as PDF so every input prints the same way.
/// PDFKit pages are not safe to draw from several threads, so drawing is locked.
final class PageSource: @unchecked Sendable {
    private let document: PDFDocument
    private let lock = NSLock()
    let sizes: [CGSize]

    init(document: PDFDocument) {
        self.document = document
        sizes = (0..<document.pageCount).map { i in
            guard let page = document.page(at: i) else { return .zero }
            let box = page.bounds(for: .cropBox).size
            return page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
        }
    }

    func draw(page index: Int, in ctx: CGContext) {
        lock.withLock { document.page(at: index)?.draw(with: .cropBox, to: ctx) }
    }
}

enum DocumentLoader {
    static let types: [UTType] = [.pdf, .image, .plainText, .rtf]

    static func load(_ url: URL) throws -> PageSource {
        let name = url.lastPathComponent
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { throw PrintError.document("“\(name)” is not a file PrintMate can print.") }

        if type.conforms(to: .pdf) {
            guard let doc = PDFDocument(url: url) else { throw PrintError.document("“\(name)” could not be opened. The PDF may be damaged.") }
            if doc.isLocked { throw PrintError.document("“\(name)” is password protected. Unlock it in Preview, save a copy, then add that.") }
            if !doc.allowsPrinting { throw PrintError.document("The author of “\(name)” has turned printing off.") }
            return PageSource(document: doc)
        }
        if type.conforms(to: .image) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = ImageProcessor.thumbnail(source, maxPixel: 6000) else {
                throw PrintError.document("“\(name)” could not be opened. The image may be damaged.")
            }
            return try images([(image, 300)])
        }
        if type.conforms(to: .rtf) || type.conforms(to: .text) {
            let text = try NSMutableAttributedString(url: url, options: [:], documentAttributes: nil)
            if !type.conforms(to: .rtf) {
                text.addAttributes([.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black],
                                   range: NSRange(location: 0, length: text.length))
            }
            guard text.length > 0 else { throw PrintError.document("“\(name)” is empty.") }
            return try paginate(text)
        }
        throw PrintError.document("PrintMate cannot open “\(name)”. Save it as a PDF from the app that made it, then add the PDF.")
    }

    static func scans(_ pages: [ScanPage]) throws -> PageSource {
        try images(pages.enumerated().map { number, page in
            guard let image = ImageProcessor.render(page, maxPixel: nil) else {
                throw PrintError.document("Scanned page \(number + 1) could not be read.")
            }
            return (image, Double(page.dpi))
        })
    }

    static func images(_ images: [(CGImage, Double)]) throws -> PageSource {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw PrintError.document("The image could not be prepared for printing.")
        }
        for (image, dpi) in images {
            var box = CGRect(x: 0, y: 0, width: Double(image.width) / dpi * 72, height: Double(image.height) / dpi * 72)
            ctx.beginPage(mediaBox: &box)
            ctx.draw(ImageProcessor.jpegBacked(image, quality: 0.92), in: box)
            ctx.endPage()
        }
        ctx.closePDF()
        guard let doc = PDFDocument(data: data as Data) else { throw PrintError.document("The image could not be prepared for printing.") }
        return PageSource(document: doc)
    }

    private static func paginate(_ text: NSAttributedString) throws -> PageSource {
        let metric = Locale.current.measurementSystem != .us
        var box = metric ? CGRect(x: 0, y: 0, width: 595, height: 842) : CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw PrintError.document("The text could not be prepared for printing.")
        }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: box.insetBy(dx: 54, dy: 54), transform: nil)
        var start = 0
        while start < text.length {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), path, nil)
            let shown = CTFrameGetVisibleStringRange(frame).length
            guard shown > 0 else { break }
            ctx.beginPDFPage(nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
            start += shown
        }
        ctx.closePDF()
        guard let doc = PDFDocument(data: data as Data) else { throw PrintError.document("The text could not be prepared for printing.") }
        return PageSource(document: doc)
    }
}
