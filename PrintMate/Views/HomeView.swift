import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                hero
                HStack(spacing: 12) {
                    ActionTile(title: "Print", detail: "PDFs, photos and text", symbol: "printer.fill", ink: Ink.cyan) { model.section = .print }
                        .dropDestination(for: URL.self) { urls, _ in model.open(urls); return true }
                    ActionTile(title: "Scan", detail: "To PDF or image", symbol: "scanner.fill", ink: Ink.magenta) { model.section = .scan }
                    ActionTile(title: "Copy", detail: "Glass or feeder to paper", symbol: "doc.on.doc.fill", ink: Ink.yellow, onInk: Color(hex: "#2B2300")) { model.section = .copy }
                    ActionTile(title: "Test page", detail: "Check print quality", symbol: "checklist", ink: Ink.black) { model.addTestPage() }
                }
                HStack(alignment: .top, spacing: 16) {
                    recentJobs
                    recentScans
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .frame(maxWidth: 1080)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var hero: some View {
        if let printer = model.printer {
            Card(padding: 28) {
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(printer.name).font(.display).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            StatusDot(printer: printer)
                            Text(statusLine(printer)).font(.system(size: 15))
                        }
                        if let paper = model.loadedPaper {
                            Label {
                                Text("\(paper.name)\(mediaName)\(trayText)")
                            } icon: { Image(systemName: "tray.full") }
                                .foregroundStyle(.secondary)
                        }
                        if printer.state == .stopped {
                            Button("Resume Printing") { model.resumePrinter() }.buttonStyle(.glassProminent)
                        }
                    }
                    Spacer(minLength: 0)
                    PrinterIllustration(supplies: model.supplies, isPrinting: printer.state == .printing,
                                        isScanning: model.scanning.isScanning || model.copying.isBusy)
                }
            }
        } else if model.hasLoaded {
            Card(padding: 28) {
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Add your printer").font(.display)
                        Text("Set it up once in System Settings and it will show up here.").foregroundStyle(.secondary)
                        Button("Open Printers & Scanners") { AppModel.openPrinterSettings() }
                            .buttonStyle(.glassProminent).controlSize(.large)
                    }
                    Spacer(minLength: 0)
                    PrinterIllustration(supplies: []).opacity(0.6)
                }
            }
        } else {
            Card { ProgressView().frame(maxWidth: .infinity, minHeight: 220) }
        }
    }

    private func statusLine(_ p: Printer) -> String {
        if model.scanning.isScanning || model.copying.isBusy { return "Scanning" }
        if p.problem == nil, p.state == .printing, let job = model.activeJobs.first(where: { $0.state == .processing }) { return "Printing “\(job.title)”" }
        return p.problem == nil && p.state == .idle ? "Ready to print" : p.statusText
    }
    private var mediaName: String { model.report?.loadedMediaType.map { ", " + MediaType(id: $0).name.lowercased() } ?? "" }
    private var trayText: String { model.report?.trayLevel.map { ", tray \($0)% full" } ?? "" }

    private var recentJobs: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                header("Recent prints") { model.section = .activity }
                if model.jobs.isEmpty {
                    Text("Things you print will be listed here.").foregroundStyle(.secondary).frame(height: 90, alignment: .top)
                }
                ForEach(model.jobs.prefix(4)) { JobRow(job: $0, compact: true) }
                Spacer(minLength: 0)
            }
        }
    }

    private var recentScans: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                header("Scanned pages") { model.section = .scan }
                if model.scanning.pages.isEmpty {
                    Text("Scans stay here until you delete them.").foregroundStyle(.secondary).frame(height: 90, alignment: .top)
                } else {
                    HStack(spacing: 12) {
                        ForEach(model.scanning.pages.suffix(4).reversed()) { page in
                            Button { model.scanning.selectedID = page.id; model.section = .scan } label: {
                                ScanPageImage(page: page, maxPixel: 320).frame(maxWidth: 90, maxHeight: 116)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func header(_ title: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.cardTitle)
            Spacer()
            Button("Show all", action: action).buttonStyle(.plain).foregroundStyle(.tint)
        }
    }
}

private struct ActionTile: View {
    let title: String, detail: String, symbol: String
    let ink: Color
    var onInk = Color.white
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.system(size: 24)).frame(height: 30)
                Spacer(minLength: 14)
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(detail).font(.system(size: 12)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(onInk)
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
            .background(ink, in: .rect(cornerRadius: 18))
            .brightness(isHovering ? 0.04 : 0)
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(PressStyle())
        .onHover { isHovering = $0 }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
