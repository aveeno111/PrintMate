import AppKit
import Observation

@MainActor @Observable
final class ScanSession {
    enum Phase: Equatable { case idle, scanning(received: Int) }

    private(set) var pages: [ScanPage] = ScanStore.load()
    var selectedID: UUID?
    private(set) var phase = Phase.idle
    var settings: ScanSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "scanSettings") }
        }
    }
    private(set) var caps: ScannerCaps?
    private(set) var feeder = FeederState.unknown
    private(set) var isReachable = true
    private var task: Task<Void, Never>?
    /// Removed pages stay on disk until the next removal or quit, so Undo works.
    private var trash: [(Int, ScanPage)] = []

    init() {
        settings = UserDefaults.standard.data(forKey: "scanSettings")
            .flatMap { try? JSONDecoder().decode(ScanSettings.self, from: $0) } ?? ScanSettings()
        selectedID = pages.last?.id
    }

    var isScanning: Bool { phase != .idle }
    var selected: ScanPage? { pages.first { $0.id == selectedID } }
    var sourceCaps: ScanSourceCaps { caps?[settings.source] ?? ScanSourceCaps() }

    var sizes: [ScanSize] {
        let c = sourceCaps
        // A4 is a hair wider than some scanners' glass, so allow a little slack.
        return ScanSize.all.filter { $0.width <= c.maxWidth + 20 && $0.height <= c.maxHeight + 20 }
    }

    func connect(_ scanner: Scanner?) async {
        caps = nil
        feeder = .unknown
        guard let scanner else { return }
        let client = ESCLClient(scanner: scanner)
        defer { client.close() }
        do {
            let found = try await client.capabilities()
            guard !Task.isCancelled else { return }
            caps = found
            isReachable = true
            if found[settings.source] == nil, let first = found.sources.first { settings.source = first }
            settle()
        } catch {
            if !Task.isCancelled { isReachable = false }
        }
    }

    /// Keeps the chosen options within what the current source offers.
    func settle() {
        let c = sourceCaps
        if !c.resolutions.contains(settings.dpi) {
            settings.dpi = c.resolutions.last { $0 <= settings.dpi } ?? c.resolutions[0]
        }
        if !sizes.contains(where: { $0.id == settings.sizeID }) { settings.sizeID = "full" }
        if caps?.feederDuplex != true { settings.duplex = false }
        if !c.colorModes.contains("RGB24") { settings.color = false }
    }

    func pollFeeder(_ scanner: Scanner) async {
        guard !isScanning else { return }
        let client = ESCLClient(scanner: scanner)
        defer { client.close() }
        guard let status = try? await client.status(), !Task.isCancelled, !isScanning else { return }
        isReachable = true
        let wasLoaded = feeder == .loaded
        feeder = status.feeder
        // Paper just went in, so the feeder is almost certainly what they want.
        if status.feeder == .loaded, !wasLoaded, caps?.feeder != nil {
            settings.source = .feeder
            settle()
        }
    }

    func start(on scanner: Scanner, failed: @escaping (String) -> Void) {
        guard !isScanning, let caps else { return }
        phase = .scanning(received: 0)
        let settings = settings
        task = Task {
            do {
                try await Self.scan(settings, caps: caps, on: scanner) { page in
                    await MainActor.run { self.receive(page) }
                }
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch { failed(error.localizedDescription) }
            phase = .idle
        }
    }

    static func scan(_ settings: ScanSettings, caps: ScannerCaps, on scanner: Scanner,
                     onPage: @escaping @Sendable (ScanPage) async -> Void) async throws {
        let client = ESCLClient(scanner: scanner)
        defer { client.close() }
        try await client.scan(settings, caps: caps) { data in
            let page = try ScanStore.add(data, dpi: settings.dpi)
            guard ImageProcessor.render(page, maxPixel: 64) != nil else {
                ScanStore.erase([page])
                throw ScanError.badPage
            }
            await onPage(page)
        }
    }

    private func receive(_ page: ScanPage) {
        pages.append(page)
        selectedID = page.id
        if case .scanning(let n) = phase { phase = .scanning(received: n + 1) }
        ScanStore.save(pages)
    }

    func cancel() { task?.cancel() }

    // MARK: Editing

    func update(_ id: UUID, _ change: (inout ScanPage) -> Void) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        change(&pages[i])
        ScanStore.save(pages)
    }

    func move(_ id: UUID, by offset: Int) {
        guard let i = pages.firstIndex(where: { $0.id == id }), pages.indices.contains(i + offset) else { return }
        pages.swapAt(i, i + offset)
        ScanStore.save(pages)
    }

    func remove(_ ids: [UUID]) {
        emptyTrash()
        trash = pages.enumerated().filter { ids.contains($1.id) }.map { ($0, $1) }
        let next = trash.first?.0 ?? 0
        pages.removeAll { ids.contains($0.id) }
        if !pages.contains(where: { $0.id == selectedID }) {
            selectedID = pages.isEmpty ? nil : pages[min(next, pages.count - 1)].id
        }
        ScanStore.save(pages)
    }

    func undoRemove() {
        for (index, page) in trash { pages.insert(page, at: min(index, pages.count)) }
        selectedID = trash.first?.1.id ?? selectedID
        trash = []
        ScanStore.save(pages)
    }

    func emptyTrash() {
        ScanStore.erase(trash.map(\.1))
        trash = []
    }
}

/// Scan straight to paper.
@MainActor @Observable
final class CopySession {
    enum Phase: Equatable { case idle, scanning(Int), sending }

    var source = ScanSource.glass
    var color = true
    var copies = 1 { didSet { if !(1...99).contains(copies) { copies = min(max(copies, 1), 99) } } }
    var duplex = false
    private(set) var phase = Phase.idle
    private var task: Task<Void, Never>?

    var isBusy: Bool { phase != .idle }

    func start(scanner: Scanner, caps: ScannerCaps, printer: Printer, details: PrinterDetails, paper: PaperSize,
               finished: @escaping (Result<Int, Error>) -> Void) {
        guard !isBusy else { return }
        phase = .scanning(0)
        var scan = ScanSettings()
        scan.source = source
        scan.color = color
        let available = caps[source]?.resolutions ?? [300]
        scan.dpi = available.contains(300) ? 300 : available.last { $0 <= 300 } ?? available[0]
        let wide = Int(paper.width / 72 * 300), tall = Int(paper.height / 72 * 300)
        scan.sizeID = ScanSize.all.first { abs($0.width - wide) < 20 && abs($0.height - tall) < 20 }?.id ?? "full"
        var settings = PrintSettings()
        settings.copies = copies
        settings.color = color
        settings.sides = duplex && details.supportsDuplex ? .longEdge : .one

        task = Task {
            let box = PageBox()
            do {
                try await ScanSession.scan(scan, caps: caps, on: scanner) { page in
                    let n = await box.add(page)
                    await MainActor.run { self.phase = .scanning(n) }
                }
                try Task.checkCancellation()
                phase = .sending
                let pages = await box.pages
                let source = try await Task.detached {
                    try DocumentLoader.scans(pages)
                }.value
                let spec = SheetSpec(paper: paper)
                let sheets = SheetComposer.plan(source.sizes.indices.map { PageRef(source: source, index: $0) }, spec)
                try await PrintSession.submit(sheets, spec: spec, title: "Copy", settings: settings, to: printer)
                finished(.success(pages.count))
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch { finished(.failure(error)) }
            // Copies are for paper only, so nothing is kept.
            ScanStore.erase(await box.pages)
            phase = .idle
        }
    }

    func cancel() { task?.cancel() }

    private actor PageBox {
        var pages: [ScanPage] = []
        func add(_ page: ScanPage) -> Int { pages.append(page); return pages.count }
    }
}
