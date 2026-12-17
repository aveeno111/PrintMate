import CoreGraphics
import Foundation

enum Scaling: String, CaseIterable, Codable, Identifiable {
    case fit, fill, actual
    var id: Self { self }
    var label: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill"
        case .actual: return "100%"
        }
    }
}

enum SheetOrientation: String, CaseIterable, Codable, Identifiable {
    case auto, portrait, landscape
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

struct PageRef: @unchecked Sendable {
    let source: PageSource
    let index: Int
    var size: CGSize { source.sizes[index] }
}

struct Sheet: Identifiable, @unchecked Sendable {
    let id: Int
    let pages: [PageRef]
    let landscape: Bool
    let columns: Int
    let rows: Int
}

struct SheetSpec: Hashable {
    var paper: PaperSize
    var scaling: Scaling = .fit
    var orientation: SheetOrientation = .auto
    var perSheet = 1
}

/// Lays pages out on paper. The on-screen preview and the printed file share this code,
/// so what is shown is what is sent.
enum SheetComposer {
    /// Size of the sheet as the reader holds it.
    static func size(of sheet: Sheet, _ spec: SheetSpec) -> CGSize {
        sheet.landscape ? CGSize(width: spec.paper.height, height: spec.paper.width)
                        : CGSize(width: spec.paper.width, height: spec.paper.height)
    }

    /// Printable area of the sheet as the reader holds it.
    static func printable(landscape: Bool, _ p: PaperSize) -> CGRect {
        landscape
            ? CGRect(x: p.bottom, y: p.right, width: p.height - p.bottom - p.top, height: p.width - p.left - p.right)
            : CGRect(x: p.left, y: p.bottom, width: p.width - p.left - p.right, height: p.height - p.bottom - p.top)
    }

    static func plan(_ pages: [PageRef], _ spec: SheetSpec) -> [Sheet] {
        let n = max(spec.perSheet, 1)
        return stride(from: 0, to: pages.count, by: n).enumerated().map { number, start in
            let group = Array(pages[start..<min(start + n, pages.count)])
            let (landscape, columns, rows) = arrangement(for: group[0].size, count: n, spec)
            return Sheet(id: number, pages: group, landscape: landscape, columns: columns, rows: rows)
        }
    }

    /// Picks the orientation and grid that show the page largest.
    private static func arrangement(for page: CGSize, count: Int, _ spec: SheetSpec) -> (Bool, Int, Int) {
        let grids = (1...count).filter { count % $0 == 0 }.map { ($0, count / $0) }
        let orientations: [Bool]
        switch spec.orientation {
        case .auto: orientations = [false, true]
        case .portrait: orientations = [false]
        case .landscape: orientations = [true]
        }
        var best = (orientations[0], grids[0].0, grids[0].1), bestScale = -1.0
        for landscape in orientations {
            let area = printable(landscape: landscape, spec.paper)
            for (c, r) in grids {
                let scale = min(area.width / Double(c) / max(page.width, 1), area.height / Double(r) / max(page.height, 1))
                if scale > bestScale * 1.001 { best = (landscape, c, r); bestScale = scale }
            }
        }
        return best
    }

    static func draw(_ sheet: Sheet, _ spec: SheetSpec, in ctx: CGContext) {
        let area = printable(landscape: sheet.landscape, spec.paper)
        let gap = spec.perSheet > 1 ? 10.0 : 0
        let cell = CGSize(width: (area.width - gap * Double(sheet.columns - 1)) / Double(sheet.columns),
                          height: (area.height - gap * Double(sheet.rows - 1)) / Double(sheet.rows))
        for (i, page) in sheet.pages.enumerated() {
            let column = i % sheet.columns, row = i / sheet.columns
            let frame = CGRect(x: area.minX + Double(column) * (cell.width + gap),
                               y: area.maxY - Double(row + 1) * cell.height - Double(row) * gap,
                               width: cell.width, height: cell.height)
            let size = page.size
            guard size.width > 0, size.height > 0 else { continue }
            let fit = min(frame.width / size.width, frame.height / size.height)
            let scale: Double
            switch spec.scaling {
            case .fit: scale = fit
            case .fill: scale = max(frame.width / size.width, frame.height / size.height)
            case .actual: scale = spec.perSheet > 1 ? min(fit, 1) : 1
            }
            ctx.saveGState()
            ctx.clip(to: frame)
            ctx.translateBy(x: frame.midX - size.width * scale / 2, y: frame.midY - size.height * scale / 2)
            ctx.scaleBy(x: scale, y: scale)
            ctx.clip(to: CGRect(origin: .zero, size: size))
            page.source.draw(page: page.index, in: ctx)
            ctx.restoreGState()
        }
    }

    /// Writes the job file. Paper is always fed portrait, so landscape sheets are turned a quarter.
    static func write(_ sheets: [Sheet], _ spec: SheetSpec, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: spec.paper.width, height: spec.paper.height)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw PrintError.document("The print file could not be created.")
        }
        for sheet in sheets {
            ctx.beginPDFPage(nil)
            if sheet.landscape {
                ctx.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: spec.paper.width, ty: 0))
            }
            draw(sheet, spec, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    static func image(_ sheet: Sheet, _ spec: SheetSpec, maxPixel: Double, color: Bool) -> CGImage? {
        let size = size(of: sheet, spec)
        let scale = maxPixel / max(size.width, size.height)
        let w = Int(size.width * scale), h = Int(size.height * scale)
        let space = color ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
        let info = color ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.none.rawValue
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        draw(sheet, spec, in: ctx)
        return ctx.makeImage()
    }
}

enum PageRange {
    /// Turns "1-3, 5" into zero-based indexes. Returns nil if the text is not a valid range.
    static func parse(_ text: String, count: Int) -> [Int]? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return Array(0..<count) }
        var out: [Int] = []
        for part in trimmed.split(separator: ",", omittingEmptySubsequences: true) {
            let ends = part.replacingOccurrences(of: "–", with: "-")
                .split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            switch ends.count {
            case 1:
                guard let n = Int(ends[0]), (1...max(count, 1)).contains(n) else { return nil }
                out.append(n - 1)
            case 2:
                guard let a = ends[0].isEmpty ? 1 : Int(ends[0]), let b = ends[1].isEmpty ? count : Int(ends[1]),
                      a >= 1, a <= b, b <= count else { return nil }
                out += (a - 1)...(b - 1)
            default: return nil
            }
        }
        return out.isEmpty ? nil : out
    }
}
