import AppKit
import Observation

enum Sides: String, Codable, CaseIterable, Identifiable {
    case one = "one-sided", longEdge = "two-sided-long-edge", shortEdge = "two-sided-short-edge"
    var id: Self { self }
    var label: String {
        switch self {
        case .one: return "Off"
        case .longEdge: return "Flip on long edge"
        case .shortEdge: return "Flip on short edge"
        }
    }
}

enum Quality: Int, Codable, CaseIterable, Identifiable {
    case draft = 3, normal, best
    var id: Self { self }
    var label: String {
        switch self {
        case .draft: return "Draft"
        case .normal: return "Normal"
        case .best: return "Best"
        }
    }
}

struct PrintDocument: Identifiable {
    let id = UUID()
    let name: String
    let source: PageSource
    let isPhoto: Bool
}

struct PrintSettings {
    var copies = 1 { didSet { copies = min(max(copies, 1), 99) } }
    var color = true
    var sides = Sides.one
    var quality = Quality.normal
    var paperID = PaperSize.a4.id
    var borderless = false
    var mediaType = "auto"
    var scaling = Scaling.fit
    var orientation = SheetOrientation.auto
    var perSheet = 1
    var range = ""
}

@MainActor @Observable
final class PrintSession {
    private(set) var documents: [PrintDocument] = []
    var settings = PrintSettings() {
        didSet { currentSheet = min(currentSheet, max(sheets.count - 1, 0)) }
    }
    var currentSheet = 0
    private(set) var isSending = false

    var pages: [PageRef] {
        documents.flatMap { d in d.source.sizes.indices.map { PageRef(source: d.source, index: $0) } }
    }
    var selectedPages: [PageRef]? {
        let all = pages
        return PageRange.parse(settings.range, count: all.count)?.map { all[$0] }
    }

    private(set) var details: PrinterDetails?
    private var preparedFor: String?

    var paper: PaperSize {
        let papers = details?.papers ?? []
        let base = papers.first { $0.id == settings.paperID } ?? papers.first ?? .a4
        if settings.borderless, let edge = papers.first(where: { $0.id == base.id + "_borderless" }) { return edge }
        return base
    }
    var basePapers: [PaperSize] { (details?.papers ?? []).filter { !$0.isBorderless } }
    var canGoBorderless: Bool { details?.papers.contains { $0.id == settings.paperID + "_borderless" } ?? false }

    var spec: SheetSpec {
        SheetSpec(paper: paper, scaling: settings.scaling, orientation: settings.orientation, perSheet: settings.perSheet)
    }
    var sheets: [Sheet] { SheetComposer.plan(selectedPages ?? [], spec) }

    /// Sheets of paper used, counting copies and both sides.
    var paperCount: Int {
        let n = sheets.count
        return (settings.sides == .one ? n : (n + 1) / 2) * settings.copies
    }

    /// Takes on a printer's abilities, starting from its own defaults and the paper that is loaded.
    func adopt(_ details: PrinterDetails, report: DeviceReport?, printerID: String) {
        self.details = details
        if preparedFor != printerID {
            preparedFor = printerID
            settings.sides = details.supportsDuplex ? Sides(rawValue: details.defaultSides) ?? .one : .one
            if let id = details.defaultPaperID { settings.paperID = id }
            if let loaded = report?.loadedPaperID, details.papers.contains(where: { $0.id == loaded }) { settings.paperID = loaded }
        }
        if !details.papers.contains(where: { $0.id == settings.paperID }), let first = basePapers.first { settings.paperID = first.id }
        if !details.supportsDuplex { settings.sides = .one }
        if !details.supportsColor { settings.color = false }
        if !details.mediaTypes.contains(where: { $0.id == settings.mediaType }) {
            settings.mediaType = details.mediaTypes.contains { $0.id == "auto" } ? "auto" : details.mediaTypes.first?.id ?? "auto"
        }
        if !canGoBorderless { settings.borderless = false }
    }

    /// Loads files off the main thread. Returns a message for each one that could not be added.
    func add(_ urls: [URL]) async -> [String] {
        var problems: [String] = []
        for url in urls {
            let result = await Task.detached { () -> Result<PageSource, Error> in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return Result { try DocumentLoader.load(url) }
            }.value
            switch result {
            case .success(let source):
                let image = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .image) ?? false
                add(PrintDocument(name: url.lastPathComponent, source: source, isPhoto: image))
            case .failure(let error): problems.append(error.localizedDescription)
            }
        }
        return problems
    }

    func add(_ document: PrintDocument) { documents.append(document) }

    func remove(_ document: PrintDocument) {
        documents.removeAll { $0.id == document.id }
        settings.range = ""
        currentSheet = min(currentSheet, max(sheets.count - 1, 0))
    }

    func clear() {
        documents = []
        settings.range = ""
        settings.copies = 1
        currentSheet = 0
    }

    var title: String {
        guard let first = documents.first else { return "PrintMate" }
        return documents.count == 1 ? first.name : "\(first.name) and \(documents.count - 1) more"
    }

    static func options(_ s: PrintSettings, paper: PaperSize) -> [String: String] {
        var o = [
            "copies": String(s.copies),
            "media": paper.id,
            "sides": s.sides.rawValue,
            "print-color-mode": s.color ? "color" : "monochrome",
            "print-quality": String(s.quality.rawValue),
            // Pages are already laid out to the sheet, so the print system must not rescale them.
            "print-scaling": "none",
        ]
        if s.mediaType != "auto", s.mediaType != "any" { o["MediaType"] = s.mediaType }
        if s.copies > 1 {
            o["multiple-document-handling"] = "separate-documents-collated-copies"
            o["Collate"] = "True"
        }
        return o
    }

    func send(to printer: Printer) async throws {
        let sheets = sheets, spec = spec
        guard !sheets.isEmpty, !isSending else { return }
        isSending = true
        defer { isSending = false }
        try await Self.submit(sheets, spec: spec, title: title, settings: settings, to: printer)
    }

    static func submit(_ sheets: [Sheet], spec: SheetSpec, title: String, settings: PrintSettings, to printer: Printer) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("printmate-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try await Task.detached { try SheetComposer.write(sheets, spec, to: file) }.value
        _ = try await CUPSService.shared.submit(file: file, title: title, to: printer.id, options: options(settings, paper: spec.paper))
    }
}
