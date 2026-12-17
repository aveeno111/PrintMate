import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
                Section {
                    row(.home); row(.print); row(.scan); row(.copy)
                }
                Section("Printer") {
                    row(.activity); row(.printer, title: "Ink & device")
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
            .safeAreaInset(edge: .bottom) { PrinterPicker().padding(10) }
        } detail: {
            Group {
                switch model.section {
                case .home: HomeView()
                case .print: PrintView()
                case .scan: ScanView()
                case .copy: CopyView()
                case .activity: ActivityView()
                case .printer: PrinterView()
                }
            }
            .navigationTitle(model.section == .printer ? "Ink & device" : model.section.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Surface.page)
            .overlay(alignment: .top) {
                if let toast = model.toast { ToastView(toast: toast, dismiss: model.dismissToast).id(toast.id) }
            }
        }
        .task(id: model.scanner) { await model.scanning.connect(model.scanner) }
        .task { if model.selectedPrinterID != nil { await model.loadDetails() } }
        .alert("Something went wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: { Text(model.problem ?? "") }
        .fileImporter(isPresented: $model.isImporting, allowedContentTypes: DocumentLoader.types, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.open(urls) }
        }
    }

    private func row(_ section: AppSection, title: String? = nil) -> some View {
        Label(title ?? section.title, systemImage: section.symbol)
            .badge(section == .activity ? model.activeJobs.count : 0)
            .tag(section)
    }
}

private struct PrinterPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.printers) { p in
                Toggle(p.name, isOn: Binding(get: { p.id == model.selectedPrinterID }, set: { _ in model.selectedPrinterID = p.id }))
            }
            if model.scanners.count > 1 {
                Section("Scan with") {
                    ForEach(model.scanners) { s in
                        Toggle(s.name, isOn: Binding(get: { s.id == model.scanner?.id }, set: { _ in model.chosenScannerID = s.id }))
                    }
                }
            }
            Divider()
            Button("Add or Remove Printers…") { AppModel.openPrinterSettings() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "printer.fill").font(.system(size: 15)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.printer?.name ?? "No printer").font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    if let p = model.printer {
                        HStack(spacing: 5) {
                            StatusDot(printer: p)
                            Text(p.statusText).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            .padding(10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
    }
}
