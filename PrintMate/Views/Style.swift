import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x808080
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }

    /// Printers report pure screen primaries. These are closer to how the inks look.
    static func ink(_ hex: String) -> Color {
        switch hex.uppercased() {
        case "#00FFFF": return Ink.cyan
        case "#FF00FF": return Ink.magenta
        case "#FFFF00": return Ink.yellow
        case "#000000": return Ink.black
        default: return Color(hex: hex)
        }
    }

    init(light: String, dark: String) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    }
}

/// The four process inks, the app's whole palette.
enum Ink {
    static let cyan = Color(hex: "#009FDA")
    static let magenta = Color(hex: "#D9197A")
    static let yellow = Color(hex: "#F6C400")
    static let black = Color(light: "#24272C", dark: "#5A616B")
}

enum Surface {
    static let card = Color(light: "#FFFFFF", dark: "#26282C")
    static let page = Color(light: "#F3F5F7", dark: "#1A1B1E")
    /// Where paper lies while it is being looked at.
    static let desk = Color(light: "#E3E7EB", dark: "#131416")
}

extension Font {
    static let display = Font.system(size: 28, weight: .semibold).width(.expanded)
    static let cardTitle = Font.system(size: 15, weight: .semibold)
}

struct Card<Content: View>: View {
    var padding = 20.0
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Surface.card, in: .rect(cornerRadius: 18))
    }
}

struct StatusDot: View {
    let printer: Printer
    var body: some View {
        Circle()
            .fill(printer.problem != nil ? Color.orange : printer.state == .printing ? Ink.cyan : Color.green)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

struct ToastView: View {
    let toast: Toast
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.symbol).foregroundStyle(.secondary)
            Text(toast.text).lineLimit(1)
            if let title = toast.actionTitle {
                Button(title) { toast.action?(); dismiss() }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(.top, 14)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Fixed bottom area of an options panel, for its one main button.
struct PanelFooter<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
    }
}

struct BigButtonLabel: View {
    let title: String
    let symbol: String
    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 14, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }
}

/// A number that can be typed or stepped.
struct CopiesField: View {
    @Binding var value: Int
    var body: some View {
        LabeledContent("Copies") {
            HStack(spacing: 8) {
                TextField("Copies", value: $value, format: .number)
                    .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 44)
                Stepper("Copies", value: $value, in: 1...99).labelsHidden()
            }
        }
    }
}
