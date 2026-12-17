import AppKit
import SwiftUI

struct ScanView: View {
    @Environment(AppModel.self) private var model
    @State private var isCropping = false

    var body: some View {
        let session = model.scanning
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    if case .scanning(let n) = session.phase {
                        ScanningBed(size: session.settings.size, received: n, isFeeder: session.settings.source == .feeder)
                    } else if let page = session.selected {
                        PageEditor(page: page, isCropping: $isCropping).id(page.id)
                    } else {
                        empty
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !session.pages.isEmpty { PageStrip() }
            }
            .background(Surface.desk)
            Divider()
            ScanOptions().frame(width: 310).background(Surface.card)
        }
        .toolbar { ScanToolbar() }
        .task(id: model.scanner) {
            guard let scanner = model.scanner else { return }
            while !Task.isCancelled {
                await session.pollFeeder(scanner)
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onChange(of: session.selectedID) { isCropping = false }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: model.scanner == nil ? "scanner" : "doc.viewfinder").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            Text(model.scanner == nil ? "Looking for a scanner" : "Ready to scan").font(.system(size: 22, weight: .semibold))
            Text(model.scanner == nil
                 ? "Switch it on and connect it to the same network. If macOS asks, let PrintMate find devices on your network."
                 : "Place your page face down on the glass, or load the feeder.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            if model.scanner == nil {
                Button("Open Local Network Settings") { AppModel.openLocalNetworkSettings() }
            }
        }
        .padding()
    }
}

/// Shown while a page is on its way. Scanners send no progress, so this only says that work is under way.
private struct ScanningBed: View {
    let size: ScanSize
    let received: Int
    let isFeeder: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ratio = size.width == 0 ? 0.727 : Double(size.width) / Double(size.height)
        VStack(spacing: 18) {
            TimelineView(.animation(paused: reduceMotion)) { time in
                let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3
                GeometryReader { g in
                    ZStack(alignment: .top) {
                        Rectangle().fill(Color(hex: "#0E1114"))
                        LinearGradient(colors: [Ink.cyan.opacity(0), Ink.cyan.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                            .frame(height: g.size.height * 0.3)
                            .overlay(alignment: .bottom) { Rectangle().fill(.white).frame(height: 2).shadow(color: Ink.cyan, radius: 10) }
                            .offset(y: g.size.height * ((reduceMotion ? 0.5 : t) * 1.3 - 0.3))
                    }
                    .clipShape(.rect(cornerRadius: 4))
                }
            }
            .aspectRatio(ratio, contentMode: .fit)
            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
            Text(received == 0 || !isFeeder ? "Scanning…" : "Scanning page \(received + 1)…").font(.system(size: 15, weight: .medium))
        }
        .padding(30)
    }
}

// MARK: - Page

struct ScanPageImage: View {
    let page: ScanPage
    let maxPixel: Int
    var cropped = true
    @State private var image: CGImage?

    private struct Key: Hashable { let page: ScanPage; let cropped: Bool }

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(.white).aspectRatio(0.707, contentMode: .fit)
            }
        }
        .clipShape(.rect(cornerRadius: 2))
        .shadow(color: .black.opacity(0.18), radius: maxPixel > 500 ? 16 : 4, y: maxPixel > 500 ? 8 : 2)
        .task(id: Key(page: page, cropped: cropped)) {
            let page = page, size = maxPixel, cropped = cropped
            let made = await Task.detached { ImageProcessor.render(page, maxPixel: size, cropped: cropped) }.value
            if !Task.isCancelled { image = made }
        }
    }
}

private struct PageEditor: View {
    @Environment(AppModel.self) private var model
    let page: ScanPage
    @Binding var isCropping: Bool
    @State private var draft = CGRect(x: 0, y: 0, width: 1, height: 1)

    var body: some View {
        ScanPageImage(page: page, maxPixel: 1800, cropped: !isCropping)
            .overlay { if isCropping { CropOverlay(rect: $draft) } }
            .padding(.horizontal, 36).padding(.top, 28).padding(.bottom, 84)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { bar.padding(.bottom, 18) }
    }

    @ViewBuilder private var bar: some View {
        let session = model.scanning
        HStack(spacing: 18) {
            if isCropping {
                Button("Find edges") { findEdges() }
                Button("Whole page") { draft = CGRect(x: 0, y: 0, width: 1, height: 1) }
                Divider().frame(height: 16)
                Button("Cancel") { isCropping = false }.keyboardShortcut(.cancelAction)
                Button("Crop") {
                    let whole = draft.width > 0.995 && draft.height > 0.995
                    session.update(page.id) { $0.crop = whole ? nil : draft }
                    isCropping = false
                }
                .fontWeight(.semibold).foregroundStyle(.tint).keyboardShortcut(.defaultAction)
            } else {
                Button { session.update(page.id) { $0.turnRight() } } label: { Label("Rotate", systemImage: "rotate.right") }
                Button { draft = page.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1); isCropping = true } label: { Label("Crop", systemImage: "crop") }
                Menu {
                    ForEach(ScanFilter.allCases) { f in
                        Toggle(isOn: Binding(get: { page.filter == f }, set: { _ in session.update(page.id) { $0.filter = f } })) {
                            Label(f.label, systemImage: f.symbol)
                        }
                    }
                } label: { Label(page.filter == .original ? "Filter" : page.filter.label, systemImage: "camera.filters") }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
                Button { copyText() } label: { Label("Copy Text", systemImage: "text.viewfinder") }
                Button { model.removePages([page.id]) } label: { Label("Delete", systemImage: "trash") }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.vertical, 11)
        .glassEffect(.regular, in: .capsule)
    }

    private func findEdges() {
        let page = page
        Task {
            let found = await Task.detached {
                ImageProcessor.render(page, maxPixel: 1200, cropped: false).flatMap(ImageProcessor.findContent)
            }.value
            if let found { withAnimation(.snappy) { draft = found } } else { model.show("crop", "No clear edges found. Drag the corners instead.") }
        }
    }

    private func copyText() {
        let page = page
        Task {
            let lines = await Task.detached { ImageProcessor.render(page, maxPixel: nil).map(ImageProcessor.recognizeText) ?? [] }.value
            guard !lines.isEmpty else { return model.show("text.viewfinder", "No text found on this page") }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.map(\.text).joined(separator: "\n"), forType: .string)
            model.show("doc.on.clipboard", "Text copied")
        }
    }
}

private struct CropOverlay: View {
    @Binding var rect: CGRect
    @State private var start: CGRect?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let frame = CGRect(x: rect.minX * w, y: rect.minY * h, width: rect.width * w, height: rect.height * h)
            ZStack(alignment: .topLeading) {
                Path { p in p.addRect(CGRect(origin: .zero, size: g.size)); p.addRect(frame) }
                    .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                Rectangle().strokeBorder(.white, lineWidth: 1.5)
                    .contentShape(.rect)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .gesture(DragGesture().onChanged { v in
                        let s = start ?? rect
                        start = s
                        rect.origin = CGPoint(x: min(max(s.minX + v.translation.width / w, 0), 1 - s.width),
                                              y: min(max(s.minY + v.translation.height / h, 0), 1 - s.height))
                    }.onEnded { _ in start = nil })
                ForEach(0..<4, id: \.self) { corner in
                    let right = corner % 2 == 1, bottom = corner > 1
                    Circle().fill(.white).shadow(radius: 2).frame(width: 14, height: 14)
                        .padding(8).contentShape(.circle)
                        .position(x: right ? frame.maxX : frame.minX, y: bottom ? frame.maxY : frame.minY)
                        .gesture(DragGesture(coordinateSpace: .global).onChanged { v in
                            let s = start ?? rect
                            start = s
                            let dx = v.translation.width / w, dy = v.translation.height / h
                            let x0 = right ? s.minX : min(max(s.minX + dx, 0), s.maxX - 0.05)
                            let x1 = right ? max(min(s.maxX + dx, 1), s.minX + 0.05) : s.maxX
                            let y0 = bottom ? s.minY : min(max(s.minY + dy, 0), s.maxY - 0.05)
                            let y1 = bottom ? max(min(s.maxY + dy, 1), s.minY + 0.05) : s.maxY
                            rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                        }.onEnded { _ in start = nil })
                }
            }
        }
    }
}

private struct PageStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.scanning
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(session.pages.enumerated()), id: \.element.id) { i, page in
                        Button { session.selectedID = page.id } label: {
                            VStack(spacing: 5) {
                                ScanPageImage(page: page, maxPixel: 240).frame(width: 64, height: 80)
                                    .padding(5)
                                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: page.id == session.selectedID ? 2.5 : 0) }
                                Text("\(i + 1)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Page \(i + 1)")
                        .id(page.id)
                        .contextMenu {
                            Button("Move Left") { session.move(page.id, by: -1) }.disabled(i == 0)
                            Button("Move Right") { session.move(page.id, by: 1) }.disabled(i == session.pages.count - 1)
                            Divider()
                            Button("Delete", role: .destructive) { model.removePages([page.id]) }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .onChange(of: session.selectedID) { _, id in withAnimation { proxy.scrollTo(id) } }
        }
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - Options

private struct ScanOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var session = model.scanning
        let caps = session.caps
        VStack(spacing: 0) {
            Form {
                Section {
                    if let caps, caps.sources.count > 1 {
                        Picker("Source", selection: $session.settings.source) {
                            ForEach(caps.sources) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if session.settings.source == .feeder {
                            switch session.feeder {
                            case .loaded: Label("Pages loaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            case .empty: Label("The feeder is empty", systemImage: "tray").foregroundStyle(.secondary)
                            case .problem: Label("Check the feeder for a jam", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            case .unknown: EmptyView()
                            }
                            if caps.feederDuplex { Toggle("Scan both sides", isOn: $session.settings.duplex) }
                        }
                    }
                    Picker("Color", selection: $session.settings.color) {
                        Text("Color").tag(true)
                        Text("Grayscale").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Picker("Size", selection: $session.settings.sizeID) {
                        ForEach(session.sizes) { Text($0.name).tag($0.id) }
                    }
                    Picker("Resolution", selection: $session.settings.dpi) {
                        ForEach(session.sourceCaps.resolutions, id: \.self) { Text(Self.label($0)).tag($0) }
                    }
                } footer: {
                    if session.settings.dpi >= 600 {
                        Text("Scans at this resolution are slow and make large files.").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .disabled(caps == nil || session.isScanning)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .onChange(of: session.settings.source) { session.settle() }

            PanelFooter {
                if let scanner = model.scanner, !session.isReachable {
                    Text("\(scanner.name) is not answering.").font(.callout).foregroundStyle(.orange)
                    Button("Try Again") { Task { await session.connect(scanner) } }
                } else if let scanner = model.scanner, caps == nil {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Connecting to \(scanner.name)") }.foregroundStyle(.secondary)
                }
                if session.isScanning {
                    Button { session.cancel() } label: { BigButtonLabel(title: "Cancel", symbol: "xmark") }
                        .buttonStyle(.glass).controlSize(.large)
                } else {
                    Button { model.startScan() } label: {
                        BigButtonLabel(title: session.settings.source == .feeder ? "Scan All Pages" : session.pages.isEmpty ? "Scan" : "Scan Next Page", symbol: "scanner.fill")
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .disabled(model.scanner == nil || caps == nil || model.copying.isBusy)
                }
            }
        }
    }

    private static func label(_ dpi: Int) -> String {
        switch dpi {
        case 150: return "150 dpi, small file"
        case 300: return "300 dpi, documents"
        case 600: return "600 dpi, photos"
        default: return "\(dpi) dpi"
        }
    }
}

// MARK: - Save, share, print

private struct ScanToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        let pages = model.scanning.pages
        ToolbarItemGroup {
            Button { model.removePages(pages.map(\.id)) } label: { Label("Delete All", systemImage: "trash") }
                .help("Delete all pages").disabled(pages.isEmpty || model.scanning.isScanning)
            Button { model.printScans() } label: { Label("Print Scans", systemImage: "printer") }
                .help("Print these pages").disabled(pages.isEmpty)
            ShareLink(item: ScanPDF(pages: pages), preview: SharePreview("Scan.pdf"))
                .help("Share as PDF").disabled(pages.isEmpty)
        }
        ToolbarItem(placement: .primaryAction) {
            Button { SavePanel.run(model) } label: { Text("Save…") }
                .keyboardShortcut("s").buttonStyle(.glassProminent).disabled(pages.isEmpty)
        }
    }
}

struct ScanPDF: Transferable {
    let pages: [ScanPage]
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { item in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(SavePanel.defaultName + ".pdf")
            try ScanExporter.writePDF(item.pages, searchable: true, to: url)
            return SentTransferredFile(url)
        }
    }
}

enum SavePanel {
    static var defaultName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm"
        return "Scan \(f.string(from: .now))"
    }

    @Observable final class Choice {
        var format = ExportFormat.pdf { didSet { onChange(format) } }
        var searchable = true
        @ObservationIgnored var onChange: (ExportFormat) -> Void = { _ in }
    }

    private struct Accessory: View {
        @Bindable var choice: Choice
        let pageCount: Int
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Format", selection: $choice.format) { ForEach(ExportFormat.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 260)
                if choice.format == .pdf {
                    Toggle("Make text searchable", isOn: $choice.searchable)
                } else if pageCount > 1 {
                    Text("Saves \(pageCount) numbered files.").foregroundStyle(.secondary)
                } else {
                    Text("Saves one image.").foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(width: 320, height: 90)
        }
    }

    @MainActor static func run(_ model: AppModel) {
        let pages = model.scanning.pages
        let panel = NSSavePanel(), choice = Choice()
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [ExportFormat.pdf.type]
        panel.canCreateDirectories = true
        choice.onChange = { [weak panel] in panel?.allowedContentTypes = [$0.type] }
        panel.accessoryView = NSHostingView(rootView: Accessory(choice: choice, pageCount: pages.count))
        panel.accessoryView?.frame = NSRect(x: 0, y: 0, width: 320, height: 90)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let format = choice.format, searchable = choice.searchable
            model.show("square.and.arrow.down", "Saving…")
            Task {
                do {
                    let files = try await Task.detached { () -> [URL] in
                        if format == .pdf {
                            // Build it aside, so a failure cannot ruin a file being replaced.
                            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("printmate-\(UUID().uuidString).pdf")
                            defer { try? FileManager.default.removeItem(at: temp) }
                            try ScanExporter.writePDF(pages, searchable: searchable, to: temp)
                            try Data(contentsOf: temp).write(to: url, options: .atomic)
                            return [url]
                        }
                        return try ScanExporter.writeImages(pages, format: format, to: url)
                    }.value
                    model.show("checkmark.circle", files.count == 1 ? "Saved “\(url.lastPathComponent)”" : "Saved \(files.count) files",
                               actionTitle: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }
                } catch {
                    model.dismissToast()
                    model.problem = error.localizedDescription
                }
            }
        }
    }
}
