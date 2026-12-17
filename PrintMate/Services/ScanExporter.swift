import AppKit
import CoreText
import Foundation
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, jpeg, png
    var id: Self { self }
    var label: String { rawValue.uppercased() }
    var type: UTType {
        switch self {
        case .pdf: return .pdf
        case .jpeg: return .jpeg
        case .png: return .png
        }
    }
}

enum ScanExporter {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// Writes one PDF. With `searchable`, recognised words go in as an invisible layer over the picture.
    static func writePDF(_ pages: [ScanPage], searchable: Bool, to url: URL) throws {
        guard let ctx = CGContext(url as CFURL, mediaBox: nil, [kCGPDFContextCreator: "PrintMate"] as CFDictionary) else {
            throw Failure(errorDescription: "The PDF could not be created in that location.")
        }
        for (number, page) in pages.enumerated() {
            try autoreleasepool {
                guard let image = ImageProcessor.render(page, maxPixel: nil) else {
                    throw Failure(errorDescription: "Page \(number + 1) could not be read.")
                }
                let dpi = Double(page.dpi)
                var box = CGRect(x: 0, y: 0, width: Double(image.width) / dpi * 72, height: Double(image.height) / dpi * 72)
                ctx.beginPage(mediaBox: &box)
                ctx.draw(ImageProcessor.jpegBacked(image, quality: 0.85), in: box)
                if searchable { drawText(ImageProcessor.recognizeText(image), in: ctx, box: box) }
                ctx.endPage()
            }
        }
        ctx.closePDF()
    }

    private static func drawText(_ lines: [TextLine], in ctx: CGContext, box: CGRect) {
        ctx.saveGState()
        ctx.setTextDrawingMode(.invisible)
        for line in lines {
            let frame = CGRect(x: line.box.minX * box.width, y: line.box.minY * box.height,
                               width: line.box.width * box.width, height: line.box.height * box.height)
            let font = CTFontCreateWithName("Helvetica" as CFString, max(frame.height * 0.8, 1), nil)
            let run = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [.font: font]))
            let width = CTLineGetTypographicBounds(run, nil, nil, nil)
            guard width > 0 else { continue }
            ctx.textMatrix = CGAffineTransform(scaleX: frame.width / width, y: 1)
            ctx.textPosition = CGPoint(x: frame.minX, y: frame.minY + frame.height * 0.2)
            CTLineDraw(run, ctx)
        }
        ctx.restoreGState()
    }

    /// Writes one image file per page. The first uses `url`; later pages get a number and never replace a file.
    static func writeImages(_ pages: [ScanPage], format: ExportFormat, to url: URL) throws -> [URL] {
        let folder = url.deletingLastPathComponent(), stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? (format.type.preferredFilenameExtension ?? "jpg") : url.pathExtension
        var written: [URL] = []
        for (number, page) in pages.enumerated() {
            try autoreleasepool {
                guard let image = ImageProcessor.render(page, maxPixel: nil),
                      let data = ImageProcessor.data(image, type: format.type, dpi: Double(page.dpi)) else {
                    throw Failure(errorDescription: "Page \(number + 1) could not be read.")
                }
                var target = url
                if number > 0 {
                    var suffix = number + 1
                    repeat {
                        target = folder.appendingPathComponent("\(stem) \(suffix).\(ext)")
                        suffix += 1
                    } while FileManager.default.fileExists(atPath: target.path)
                }
                try data.write(to: target, options: .atomic)
                written.append(target)
            }
        }
        return written
    }
}
