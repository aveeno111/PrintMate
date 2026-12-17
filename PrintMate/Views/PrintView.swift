import SwiftUI

struct PrintView: View {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if model.printing.documents.isEmpty { dropZone } else { desk }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Surface.desk)
            .dropDestination(for: URL.self) { urls, _ in model.open(urls); return true } isTargeted: { isTargeted = $0 }
            Divider()
            PrintOptions().frame(width: 310).background(Surface.card)
        }
    }

    private var dropZone: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.doc").font(.system(size: 44, weight: .light)).foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text("Drop files to print").font(.system(size: 22, weight: .semibold))
            Text("PDFs, photos and text files. Add several to print them together.").foregroundStyle(.secondary)
            Button("Choose Files…") { model.isImporting = true }.buttonStyle(.glassProminent).controlSize(.large).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                .background(isTargeted ? Color.accentColor.opacity(0.08) : .clear, in: .rect(cornerRadius: 22))
        }
        .padding(24)
    }

    private var desk: some View {
        let session = model.printing, sheets = session.sheets
        return VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(session.documents) { d in
                        HStack(spacing: 7) {
                            Image(systemName: d.isPhoto ? "photo" : "doc.text").foregroundStyle(.secondary)
                            Text(d.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
                            Button { session.remove(d) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove").accessibilityLabel("Remove \(d.name)")
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Surface.card, in: .capsule)
                    }
                    Button { model.isImporting = true } label: { Label("Add", systemImage: "plus") }
                        .buttonStyle(.plain).foregroundStyle(.tint).padding(.horizontal, 8)
                }
                .padding(14)
            }
            .scrollIndicators(.never)

            if sheets.isEmpty {
                ContentUnavailableView("No pages to show", systemImage: "doc.questionmark", description: Text("Check the page range."))
            } else {
                let sheet = sheets[min(session.currentSheet, sheets.count - 1)]
                SheetPreview(sheet: sheet, spec: session.spec, color: session.settings.color)
                    .padding(.horizontal, 36).padding(.bottom, sheets.count > 1 ? 70 : 30).padding(.top, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) {
                        if sheets.count > 1 { pager(sheets.count).padding(.bottom, 18) }
                    }
            }
        }
    }

    private func pager(_ count: Int) -> some View {
        let session = model.printing
        return HStack(spacing: 14) {
            Button { session.currentSheet -= 1 } label: { Image(systemName: "chevron.left") }
                .disabled(session.currentSheet == 0).keyboardShortcut(.leftArrow, modifiers: .command).accessibilityLabel("Previous sheet")
            Text("\(session.currentSheet + 1) of \(count)").monospacedDigit()
            Button { session.currentSheet += 1 } label: { Image(systemName: "chevron.right") }
                .disabled(session.currentSheet >= count - 1).keyboardShortcut(.rightArrow, modifiers: .command).accessibilityLabel("Next sheet")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }
}

private struct SheetPreview: View {
    let sheet: Sheet
    let spec: SheetSpec
    let color: Bool
    @State private var image: CGImage?

    private struct Key: Hashable {
        let pages: [String], landscape: Bool, columns: Int, rows: Int, spec: SheetSpec, color: Bool
    }
    private var key: Key {
        Key(pages: sheet.pages.map { "\(ObjectIdentifier($0.source).hashValue)-\($0.index)" }, landscape: sheet.landscape,
            columns: sheet.columns, rows: sheet.rows, spec: spec, color: color)
    }

    var body: some View {
        let size = SheetComposer.size(of: sheet, spec)
        ZStack {
            Rectangle().fill(.white)
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 2))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
        .task(id: key) {
            let sheet = sheet, spec = spec, color = color
            let made = await Task.detached { SheetComposer.image(sheet, spec, maxPixel: 1600, color: color) }.value
            if !Task.isCancelled { image = made }
        }
        .accessibilityLabel("Preview of sheet \(sheet.id + 1)")
    }
}

private struct PrintOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var session = model.printing
        let details = session.details
        VStack(spacing: 0) {
            Form {
                Section {
                    CopiesField(value: $session.settings.copies)
                    if details?.supportsColor ?? true {
                        Picker("Color", selection: $session.settings.color) {
                            Text("Color").tag(true)
                            Text("Black").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    if details?.supportsDuplex ?? false {
                        Picker("Both sides", selection: $session.settings.sides) {
                            ForEach(Sides.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    Picker("Quality", selection: $session.settings.quality) {
                        ForEach(Quality.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section("Paper") {
                    Picker("Size", selection: $session.settings.paperID) {
                        if session.basePapers.isEmpty { Text("A4").tag(PaperSize.a4.id) }
                        ForEach(session.basePapers) { Text($0.name).tag($0.id) }
                    }
                    if let types = details?.mediaTypes, types.count > 1 {
                        Picker("Type", selection: $session.settings.mediaType) {
                            ForEach(types) { Text($0.name).tag($0.id) }
                        }
                    }
                    Toggle("Borderless", isOn: $session.settings.borderless).disabled(!session.canGoBorderless)
                    if let loaded = model.loadedPaper, loaded.baseID != session.settings.paperID {
                        Label("The tray has \(loaded.name) loaded.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                Section("Layout") {
                    Picker("Scale", selection: $session.settings.scaling) {
                        ForEach(Scaling.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Orientation", selection: $session.settings.orientation) {
                        ForEach(SheetOrientation.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Pages per sheet", selection: $session.settings.perSheet) {
                        ForEach([1, 2, 4, 6, 9], id: \.self) { Text("\($0)").tag($0) }
                    }
                    TextField("Pages", text: $session.settings.range, prompt: Text("All"))
                    if session.selectedPages == nil {
                        Text("Use page numbers up to \(session.pages.count), such as 1-3, 5.").font(.callout).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            PanelFooter {
                if !session.sheets.isEmpty {
                    let n = session.paperCount
                    Text(n == 1 ? "Uses 1 sheet of paper" : "Uses \(n) sheets of paper").font(.callout).foregroundStyle(.secondary)
                }
                Button { model.sendPrint() } label: {
                    BigButtonLabel(title: session.isSending ? "Sending…" : "Print", symbol: "printer.fill")
                }
                .buttonStyle(.glassProminent).controlSize(.large)
                .disabled(session.sheets.isEmpty || session.isSending || model.printer == nil)
            }
        }
    }
}
