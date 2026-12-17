import AppKit
import Observation
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case home, print, scan, copy, activity, printer
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: return "house"
        case .print: return "printer"
        case .scan: return "scanner"
        case .copy: return "doc.on.doc"
        case .activity: return "clock"
        case .printer: return "drop"
        }
    }
}

struct Toast: Identifiable {
    let id = UUID()
    let symbol: String
    let text: String
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
}

@MainActor @Observable
final class AppModel {
    var section = AppSection.home
    private(set) var printers: [Printer] = []
    private(set) var jobs: [PrintJob] = []
    private(set) var details: [String: PrinterDetails] = [:]
    private(set) var reports: [String: DeviceReport] = [:]
    private(set) var scanners: [Scanner] = []
    private(set) var hasLoaded = false
    var selectedPrinterID: String? {
        didSet {
            UserDefaults.standard.set(selectedPrinterID, forKey: "printer")
            if oldValue != selectedPrinterID { Task { await loadDetails() } }
        }
    }
    var chosenScannerID: String?

    let printing = PrintSession()
    let scanning = ScanSession()
    let copying = CopySession()

    private(set) var toast: Toast?
    var problem: String?
    var isImporting = false
    private let browser = ScannerBrowser()

    init() { selectedPrinterID = UserDefaults.standard.string(forKey: "printer") }

    var printer: Printer? { printers.first { $0.id == selectedPrinterID } }
    var report: DeviceReport? { selectedPrinterID.flatMap { reports[$0] } }
    /// Fresh from the printer when it answered, otherwise the print system's last known levels.
    var supplies: [Supply] {
        if let live = report?.supplies, !live.isEmpty { return live }
        return printer?.supplies ?? []
    }
    var scanner: Scanner? {
        if let chosen = scanners.first(where: { $0.id == chosenScannerID }) { return chosen }
        if let uuid = printer?.uuid, let same = scanners.first(where: { $0.uuid == uuid }) { return same }
        return scanners.first
    }
    var activeJobs: [PrintJob] { jobs.filter(\.state.isActive) }
    var loadedPaper: PaperSize? {
        guard let id = report?.loadedPaperID, let printerID = selectedPrinterID else { return nil }
        return details[printerID]?.papers.first { $0.id == id }
    }

    // MARK: Live updates

    func run() async {
        browser.onChange = { [weak self] in self?.scanners = $0 }
        browser.start()
        // On its own, because a sleeping printer can take a while to answer.
        let reports = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(report == nil ? 10 : 60))
                await loadReport()
            }
        }
        defer { reports.cancel() }
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(activeJobs.isEmpty ? 5 : 2))
        }
    }

    func refresh() async {
        let found = await CUPSService.shared.printers()
        if found != printers { printers = found }
        hasLoaded = true
        if printer == nil { selectedPrinterID = (found.first(where: \.isDefault) ?? found.first)?.id }

        let latest = await CUPSService.shared.jobs()
        let before = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0.state) })
        for job in latest where before[job.id]?.isActive == true && !job.state.isActive {
            if job.state == .completed { show("checkmark.circle", "Printed “\(job.title)”") }
            if job.state == .aborted { show("exclamationmark.triangle", "“\(job.title)” failed to print") }
        }
        if latest != jobs { jobs = latest }
    }

    func loadDetails() async {
        guard let id = selectedPrinterID else { return }
        if details[id] == nil, let found = await CUPSService.shared.details(for: id) { details[id] = found }
        if let d = details[id], id == selectedPrinterID { printing.adopt(d, report: reports[id], printerID: id) }
        await loadReport()
    }

    func loadReport() async {
        guard let id = selectedPrinterID, let report = await CUPSService.shared.report(for: id) else { return }
        let isFirst = reports[id] == nil
        reports[id] = report
        // Start with the paper that is really in the tray, unless work has already begun.
        if isFirst, id == selectedPrinterID, printing.documents.isEmpty, let loaded = report.loadedPaperID,
           details[id]?.papers.contains(where: { $0.id == loaded }) == true {
            printing.settings.paperID = loaded
        }
    }

    // MARK: Actions

    func show(_ symbol: String, _ text: String, actionTitle: String? = nil, action: (@MainActor () -> Void)? = nil) {
        let new = Toast(symbol: symbol, text: text, actionTitle: actionTitle, action: action)
        withAnimation(.snappy) { toast = new }
        Task {
            try? await Task.sleep(for: .seconds(action == nil ? 3 : 7))
            if toast?.id == new.id { dismissToast() }
        }
    }

    func dismissToast() { withAnimation(.snappy) { toast = nil } }

    func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        section = .print
        Task {
            let problems = await printing.add(urls)
            if !problems.isEmpty { problem = problems.joined(separator: "\n\n") }
        }
    }

    func sendPrint() {
        guard let printer, !printing.sheets.isEmpty else { return }
        Task {
            do {
                try await printing.send(to: printer)
                printing.clear()
                show("paperplane", "Sent to \(printer.name)", actionTitle: "View") { self.section = .activity }
                await refresh()
            } catch { problem = error.localizedDescription }
        }
    }

    func startScan() {
        guard let scanner else { return }
        section = .scan
        scanning.start(on: scanner) { [weak self] in self?.problem = $0 }
    }

    func startCopy() {
        guard let scanner, let printer, let caps = scanning.caps, let details = details[printer.id] else { return }
        let paper = loadedPaper ?? printing.basePapers.first { $0.id == details.defaultPaperID } ?? .a4
        copying.start(scanner: scanner, caps: caps, printer: printer, details: details, paper: paper) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let n):
                show("doc.on.doc", n == 1 ? "Copy sent to \(printer.name)" : "\(n)-page copy sent to \(printer.name)")
                Task { await self.refresh() }
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    func cancel(_ job: PrintJob) {
        Task {
            do { try await CUPSService.shared.cancel(job) } catch { problem = error.localizedDescription }
            await refresh()
        }
    }

    func resumePrinter() {
        guard let printer else { return }
        Task {
            do { try await CUPSService.shared.resume(printer.id) } catch { problem = error.localizedDescription }
            await refresh()
        }
    }

    func removePages(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        scanning.remove(ids)
        show("trash", ids.count == 1 ? "Page deleted" : "\(ids.count) pages deleted", actionTitle: "Undo") { [weak self] in
            self?.scanning.undoRemove()
        }
    }

    func printScans() {
        let pages = scanning.pages
        Task {
            do {
                let source = try await Task.detached {
                    try DocumentLoader.scans(pages)
                }.value
                printing.add(PrintDocument(name: "Scan", source: source, isPhoto: false))
                section = .print
            } catch { problem = error.localizedDescription }
        }
    }

    func addTestPage() {
        do {
            printing.add(PrintDocument(name: "Test page", source: try TestPage.make(), isPhoto: false))
            section = .print
        } catch { problem = error.localizedDescription }
    }

    static func openLocalNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
    }

    static func openPrinterSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Print-Scan-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}
