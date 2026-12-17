import AppKit
import PDFKit

/// A page that shows clogged nozzles, banding and misaligned colour at a glance.
enum TestPage {
    static func make() throws -> PageSource {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw PrintError.document("The test page could not be created.")
        }
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        func text(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight = .regular) {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: x, y: y))
        }
        text("Print test page", 48, 760, 28, .bold)
        text("Each bar should be smooth, with no white lines or missing steps.", 48, 736, 11)

        let inks: [(String, CGColor)] = [("Cyan", CGColor(red: 0, green: 1, blue: 1, alpha: 1)), ("Magenta", CGColor(red: 1, green: 0, blue: 1, alpha: 1)),
                                         ("Yellow", CGColor(red: 1, green: 1, blue: 0, alpha: 1)), ("Black", CGColor(red: 0, green: 0, blue: 0, alpha: 1))]
        for (i, ink) in inks.enumerated() {
            let y = 660 - Double(i) * 66
            text(ink.0, 48, y + 16, 12, .medium)
            for step in 0..<10 {
                ctx.setFillColor(ink.1.copy(alpha: 1 - Double(step) * 0.1)!)
                ctx.fill(CGRect(x: 120 + Double(step) * 42.7, y: y, width: 42.8, height: 48))
            }
        }
        text("Fine lines", 48, 418, 12, .medium)
        for i in 0..<60 {
            ctx.setStrokeColor(gray: 0, alpha: 1)
            ctx.setLineWidth(0.25 + Double(i) * 0.02)
            ctx.strokeLineSegments(between: [CGPoint(x: 122 + Double(i) * 7.1, y: 398), CGPoint(x: 122 + Double(i) * 7.1, y: 444)])
        }
        text("Small text", 48, 350, 12, .medium)
        for (i, size) in [6.0, 8, 10, 12, 16].enumerated() {
            text("The quick brown fox jumps over the lazy dog, \(Int(size)) pt", 120, 360 - Double(i) * 22, size)
        }
        ctx.setLineWidth(0.5)
        ctx.stroke(CGRect(x: 28, y: 28, width: 539, height: 786))

        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        guard let doc = PDFDocument(data: data as Data) else { throw PrintError.document("The test page could not be created.") }
        return PageSource(document: doc)
    }
}
