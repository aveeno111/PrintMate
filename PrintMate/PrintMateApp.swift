import SwiftUI

/// Receives files from Finder and the Dock. SwiftUI's own hook only passes on the first of several.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var waiting: [URL] = []
    var open: (([URL]) -> Void)? {
        didSet {
            guard !waiting.isEmpty else { return }
            open?(waiting)
            waiting = []
        }
    }

    #if DEBUG
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lets dark mode be checked without changing the whole Mac.
        if ProcessInfo.processInfo.environment["PRINTMATE_DARK"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) }
    }
    #endif

    func application(_ application: NSApplication, open urls: [URL]) {
        if let open { open(urls) } else { waiting += urls }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PrintMateApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("PrintMate", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 640)
                .task { await model.run() }
                .onAppear { delegate.open = { model.open($0) } }
        }
        .defaultSize(width: 1160, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Files to Print…") { model.section = .print; model.isImporting = true }
                    .keyboardShortcut("o")
                Button("Scan") { model.startScan() }
                    .keyboardShortcut("r")
                    .disabled(model.scanner == nil || model.scanning.caps == nil || model.scanning.isScanning)
            }
            CommandGroup(replacing: .printItem) {
                Button("Print") { model.sendPrint() }
                    .keyboardShortcut("p")
                    .disabled(model.printer == nil || model.printing.sheets.isEmpty || model.printing.isSending)
            }
            CommandMenu("Go") {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { i, section in
                    Button(section.title) { model.section = section }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
            }
        }
    }
}
