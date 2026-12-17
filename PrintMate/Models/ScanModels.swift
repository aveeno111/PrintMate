import CoreGraphics
import Foundation

struct ScanPage: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let file: String
    let dpi: Int
    let date: Date
    /// Clockwise quarter turns.
    var turns = 0
    var filter = ScanFilter.original
    /// Normalised to the turned page, origin top left.
    var crop: CGRect?

    var url: URL { ScanStore.folder.appendingPathComponent(file) }

    mutating func turnRight() {
        turns = (turns + 1) % 4
        if let c = crop { crop = CGRect(x: 1 - c.minY - c.height, y: c.minX, width: c.height, height: c.width) }
    }
}

/// Scanned pages are kept on disk, so quitting never loses a scan.
enum ScanStore {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("PrintMate/Scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    private static var index: URL { folder.appendingPathComponent("pages.json") }

    static func load() -> [ScanPage] {
        guard let data = try? Data(contentsOf: index), let pages = try? JSONDecoder().decode([ScanPage].self, from: data) else { return [] }
        // Clear out images left behind by deleted pages and finished copies.
        let known = Set(pages.map(\.file))
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasSuffix(".jpg") && !known.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
        return pages.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    static func save(_ pages: [ScanPage]) {
        try? JSONEncoder().encode(pages).write(to: index, options: .atomic)
    }

    static func add(_ image: Data, dpi: Int) throws -> ScanPage {
        let id = UUID()
        let page = ScanPage(id: id, file: "\(id.uuidString).jpg", dpi: dpi, date: .now)
        try image.write(to: page.url, options: .atomic)
        return page
    }

    static func erase(_ pages: [ScanPage]) {
        for page in pages { try? FileManager.default.removeItem(at: page.url) }
    }
}

struct Scanner: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let baseURL: URL
    let uuid: String?
}

enum ScanSource: String, CaseIterable, Codable, Identifiable, Sendable {
    case glass, feeder
    var id: Self { self }
    var label: String { self == .glass ? "Glass" : "Feeder" }
}

struct ScanSourceCaps: Hashable, Sendable {
    /// Largest area, in 1/300 inch.
    var maxWidth = 2550, maxHeight = 3508
    var resolutions = [75, 150, 300]
    var colorModes = ["RGB24", "Grayscale8"]
}

struct ScannerCaps: Hashable, Sendable {
    var version = "2.0"
    var glass: ScanSourceCaps?
    var feeder: ScanSourceCaps?
    var feederDuplex = false

    subscript(_ source: ScanSource) -> ScanSourceCaps? { source == .glass ? glass : feeder }
    var sources: [ScanSource] { ScanSource.allCases.filter { self[$0] != nil } }
}

enum FeederState: Sendable { case unknown, empty, loaded, problem }

struct ScannerStatus: Sendable {
    var isIdle = true
    /// Halted by a fault such as a jam or an open cover, rather than busy with a job.
    var isStopped = false
    var feeder = FeederState.unknown
}

struct ScanSize: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// 1/300 inch. Zero means the whole area.
    let width, height: Int

    static let all: [ScanSize] = [
        .init(id: "full", name: "Full area", width: 0, height: 0),
        .init(id: "a4", name: "A4", width: 2480, height: 3508),
        .init(id: "letter", name: "US Letter", width: 2550, height: 3300),
        .init(id: "legal", name: "US Legal", width: 2550, height: 4200),
        .init(id: "a5", name: "A5", width: 1748, height: 2480),
        .init(id: "photo46", name: "4 × 6 in photo", width: 1200, height: 1800),
        .init(id: "photo57", name: "5 × 7 in photo", width: 1500, height: 2100),
    ]
}

struct ScanSettings: Codable, Hashable, Sendable {
    var source = ScanSource.glass
    var color = true
    var dpi = 300
    var sizeID = "a4"
    var duplex = false

    var size: ScanSize { ScanSize.all.first { $0.id == sizeID } ?? ScanSize.all[0] }
}
