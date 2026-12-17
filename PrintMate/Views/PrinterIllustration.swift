import SwiftUI

/// A drawing of an ink-tank printer whose tanks show the real levels.
/// Paper slides out while printing and light sweeps the lid while scanning.
struct PrinterIllustration: View {
    let supplies: [Supply]
    var isPrinting = false
    var isScanning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let shell = Color(light: "#FBFCFD", dark: "#454A52")
    private let shellShade = Color(light: "#DDE3E9", dark: "#33373D")
    private let trim = Color(light: "#3A4048", dark: "#1C1F23")

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !(isPrinting || isScanning))) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                Ellipse().fill(.black.opacity(0.16)).frame(width: 300, height: 22).blur(radius: 10).offset(x: 10, y: 203)
                feeder
                scannerLid(t)
                bodyShell
                screen
                if !supplies.isEmpty { tanks }
                tray(t)
            }
            .frame(width: 320, height: 226, alignment: .topLeading)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: String {
        let levels = supplies.map { "\($0.name) \($0.level.map { "\($0)%" } ?? "unknown")" }.joined(separator: ", ")
        return levels.isEmpty ? "Printer" : "Printer, ink levels: \(levels)"
    }

    private var feeder: some View {
        ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 10)
                .fill(shellShade).frame(width: 196, height: 34).offset(x: 46, y: 16)
            RoundedRectangle(cornerRadius: 3).fill(trim.opacity(0.85)).frame(width: 150, height: 5).offset(x: 72, y: 24)
        }
    }

    private func scannerLid(_ t: Double) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7).fill(shell).frame(width: 276, height: 20).offset(x: 22, y: 46)
            Rectangle().fill(trim).frame(width: 264, height: 4).offset(x: 28, y: 66)
            if isScanning {
                let x = reduceMotion ? 130 : 110 * (1 + sin(t * 1.6))
                Capsule().fill(.white).frame(width: 44, height: 4).shadow(color: Ink.cyan, radius: 8).shadow(color: Ink.cyan, radius: 4)
                    .offset(x: 28 + x, y: 66)
            }
        }
    }

    private var bodyShell: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(LinearGradient(colors: [shell, shellShade], startPoint: .top, endPoint: .bottom))
            .frame(width: 288, height: 126)
            .offset(x: 16, y: 70)
    }

    private var screen: some View {
        RoundedRectangle(cornerRadius: 6).fill(trim)
            .frame(width: 84, height: 46)
            .overlay {
                HStack(spacing: 7) {
                    ForEach([Ink.cyan, Ink.magenta, Ink.yellow], id: \.self) { RoundedRectangle(cornerRadius: 3).fill($0).frame(width: 16, height: 16) }
                }
            }
            .offset(x: 204, y: 84)
    }

    private var tanks: some View {
        HStack(spacing: 5) {
            ForEach(supplies.prefix(6)) { supply in
                TankShape(supply: supply).frame(width: supplies.count > 4 ? 18 : 26)
            }
        }
        .padding(6)
        .frame(height: 72)
        .background(trim, in: .rect(cornerRadius: 9))
        .offset(x: 34, y: 84)
    }

    private func tray(_ t: Double) -> some View {
        let out = isPrinting ? (reduceMotion ? 0.7 : t.truncatingRemainder(dividingBy: 2.4) / 2.4) : 0
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(trim).frame(width: 208, height: 12).offset(x: 56, y: 168)
            if isPrinting {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach([110.0, 140, 90], id: \.self) { Capsule().fill(.gray.opacity(0.35)).frame(width: $0, height: 3) }
                }
                .frame(width: 180, height: 34)
                .background(.white)
                .offset(y: -34 + 34 * min(out * 1.4, 1))
                .frame(width: 180, height: 34, alignment: .top)
                .clipped()
                .offset(x: 70, y: 175)
            }
            UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 2)
                .fill(shellShade).frame(width: 236, height: 12).offset(x: 42, y: 198)
        }
    }
}

struct TankShape: View {
    let supply: Supply
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.14))
                LinearGradient(colors: supply.colors.map { Color.ink($0) }, startPoint: .leading, endPoint: .trailing)
                    .frame(height: g.size.height * Double(supply.level ?? 0) / 100)
                    .clipShape(.rect(cornerRadius: 5))
                    .animation(.smooth(duration: 0.8), value: supply.level)
                RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.22))
            }
            .overlay(alignment: .leading) {
                Capsule().fill(.white.opacity(0.35)).frame(width: 2.5).padding(.vertical, 6).padding(.leading, 4)
            }
        }
    }
}
