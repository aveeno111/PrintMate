import SwiftUI

struct CopyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var copy = model.copying
        let caps = model.scanning.caps
        let details = model.printer.flatMap { model.details[$0.id] }
        HStack(spacing: 0) {
            VStack(spacing: 26) {
                PrinterIllustration(supplies: model.supplies, isPrinting: copy.phase == .sending, isScanning: copy.isBusy && copy.phase != .sending)
                    .scaleEffect(1.25).frame(width: 400, height: 283)
                VStack(spacing: 8) {
                    Text(title).font(.system(size: 22, weight: .semibold))
                    Text(subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Surface.desk)
            Divider()
            VStack(spacing: 0) {
                Form {
                    Section {
                        CopiesField(value: $copy.copies)
                        if let caps, caps.sources.count > 1 {
                            Picker("Source", selection: $copy.source) { ForEach(caps.sources) { Text($0.label).tag($0) } }
                                .pickerStyle(.segmented)
                        }
                        Picker("Color", selection: $copy.color) {
                            Text("Color").tag(true)
                            Text("Black").tag(false)
                        }
                        .pickerStyle(.segmented)
                        if copy.source == .feeder, details?.supportsDuplex == true { Toggle("Print on both sides", isOn: $copy.duplex) }
                    } footer: {
                        if let paper = model.loadedPaper {
                            Text("Copies are printed on the \(paper.name) paper in the tray.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(copy.isBusy)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                PanelFooter {
                    if copy.isBusy {
                        Button { copy.cancel() } label: { BigButtonLabel(title: "Cancel", symbol: "xmark") }
                            .buttonStyle(.glass).controlSize(.large)
                    } else {
                        Button { model.startCopy() } label: { BigButtonLabel(title: "Copy", symbol: "doc.on.doc.fill") }
                            .buttonStyle(.glassProminent).controlSize(.large)
                            .disabled(caps == nil || details == nil || model.scanning.isScanning)
                    }
                }
            }
            .frame(width: 310)
            .background(Surface.card)
        }
        .task(id: caps) {
            if let caps, caps[copy.source] == nil, let first = caps.sources.first { copy.source = first }
        }
    }

    private var title: String {
        switch model.copying.phase {
        case .idle: return model.scanner == nil ? "Looking for a scanner" : "Make a copy"
        case .scanning(let n): return n == 0 || model.copying.source == .glass ? "Scanning…" : "Scanning page \(n + 1)…"
        case .sending: return "Sending to the printer…"
        }
    }
    private var subtitle: String {
        if model.scanner == nil { return "Copying needs a scanner on the same network as this Mac." }
        return model.copying.source == .glass ? "Place your page face down on the glass and close the lid."
                                              : "Load your pages in the feeder. Every page is copied in order."
    }
}
