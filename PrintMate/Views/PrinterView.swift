import SwiftUI

struct PrinterView: View {
    @Environment(AppModel.self) private var model
    @State private var isRefreshing = false

    var body: some View {
        if let printer = model.printer {
            ScrollView {
                VStack(spacing: 16) {
                    Card(padding: 26) { ink }
                    HStack(alignment: .top, spacing: 16) {
                        paper
                        device(printer)
                    }
                }
                .padding(20)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
            .toolbar {
                Button { refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(isRefreshing).help("Ask the printer again")
            }
            .task(id: printer.id) { await model.loadReport() }
        } else {
            ContentUnavailableView {
                Label("No printer", systemImage: "printer")
            } description: { Text("Add one in System Settings and it will show up here.") } actions: {
                Button("Open Printers & Scanners") { AppModel.openPrinterSettings() }
            }
        }
    }

    private func refresh() {
        isRefreshing = true
        Task { await model.loadReport(); isRefreshing = false }
    }

    @ViewBuilder private var ink: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Ink").font(.cardTitle)
            if model.supplies.isEmpty {
                Text("This printer does not report its ink levels.").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 28) {
                    ForEach(model.supplies) { s in
                        HStack(spacing: 14) {
                            TankShape(supply: s).frame(width: 40, height: 104).background(Color(light: "#3A4048", dark: "#141619"), in: .rect(cornerRadius: 5))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.level.map { "\($0)%" } ?? "Unknown").font(.system(size: 22, weight: .semibold).width(.expanded)).monospacedDigit()
                                Text(s.name).foregroundStyle(.secondary)
                                if s.isLow { Label("Low", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("These are the levels the printer reports. On refillable tanks they can be estimates, so check the tanks themselves before a big job.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var paper: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("Paper").font(.cardTitle)
                if let loaded = model.loadedPaper {
                    row("Loaded", loaded.name)
                    row("Size", loaded.dimensions)
                    if let type = model.report?.loadedMediaType { row("Type", MediaType(id: type).name) }
                    if let level = model.report?.trayLevel {
                        VStack(alignment: .leading, spacing: 6) {
                            row("Tray", "\(level)% full")
                            ProgressView(value: Double(level), total: 100).accessibilityHidden(true)
                        }
                    }
                } else if model.report == nil {
                    Text("PrintMate can't reach the printer to ask. Check that it is on, and that PrintMate is allowed under Local Network in Privacy & Security settings.")
                        .foregroundStyle(.secondary)
                    Button("Open Local Network Settings") { AppModel.openLocalNetworkSettings() }
                } else {
                    Text("This printer does not report what paper is loaded.").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func device(_ printer: Printer) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("Device").font(.cardTitle)
                row("Status", printer.statusText)
                row("Model", printer.model)
                if let firmware = model.report?.firmware { row("Firmware", firmware) }
                row("Scanner", model.scanner?.name ?? "Not found")
                HStack {
                    if let page = model.report?.webPage { Link("Printer Web Page", destination: page).buttonStyle(.bordered) }
                    Button("System Settings") { AppModel.openPrinterSettings() }
                }
                .padding(.top, 4)
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }
}
