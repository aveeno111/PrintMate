import Foundation

struct Supply: Identifiable, Hashable {
    var id: String { name }
    let name: String
    /// Hex colours such as "#00FFFF". Tri-colour cartridges report several.
    let colors: [String]
    /// Percentage, or nil when the printer does not know.
    let level: Int?
    let lowLevel: Int

    var isLow: Bool { level.map { $0 <= max(lowLevel, 10) } ?? false }
}

enum PrinterState: Hashable {
    case idle, printing, stopped

    init(ipp: Int) {
        switch ipp {
        case 4: self = .printing
        case 5: self = .stopped
        default: self = .idle
        }
    }
}

struct Printer: Identifiable, Hashable {
    /// The CUPS queue name.
    let id: String
    let name: String
    let model: String
    let location: String
    let isDefault: Bool
    let state: PrinterState
    let reasons: [String]
    let isAcceptingJobs: Bool
    let deviceURI: String
    let supplies: [Supply]

    var uuid: String? {
        URLComponents(string: deviceURI)?.queryItems?.first { $0.name.lowercased() == "uuid" }?.value?.lowercased()
    }

    /// The most important problem the printer is reporting, in plain words.
    var problem: String? {
        for reason in reasons {
            if let text = PrinterReason.describe(reason) { return text }
        }
        if state == .stopped { return "Printing is paused" }
        if !isAcceptingJobs { return "Not accepting new jobs" }
        return nil
    }

    var statusText: String {
        if let problem { return problem }
        return state == .printing ? "Printing" : "Ready"
    }
}

enum PrinterReason {
    static func describe(_ raw: String) -> String? {
        var key = raw
        for suffix in ["-report", "-warning", "-error"] where key.hasSuffix(suffix) {
            key.removeLast(suffix.count)
        }
        switch key {
        case "media-empty", "media-needed": return "Out of paper"
        case "media-low": return "Paper is running low"
        case "media-jam": return "Paper jam"
        case "door-open", "cover-open", "interlock-open": return "A cover is open"
        case "marker-supply-empty", "toner-empty": return "Out of ink"
        case "marker-supply-low", "toner-low": return "Ink is running low"
        case "offline", "shutdown": return "Offline"
        case "timed-out", "connecting-to-device": return "Trying to reach the printer"
        case "output-area-full": return "Output tray is full"
        case "output-tray-missing": return "Output tray is missing"
        case "input-tray-missing": return "Paper tray is missing"
        case "paused", "moving-to-paused": return "Printing is paused"
        default: return nil
        }
    }
}

struct PaperSize: Identifiable, Hashable {
    /// PWG media name, e.g. "iso_a4_210x297mm".
    let id: String
    /// Dimensions and margins in points, portrait.
    let width, height: Double
    let left, bottom, right, top: Double

    var isBorderless: Bool { id.hasSuffix("_borderless") }
    var baseID: String { isBorderless ? String(id.dropLast("_borderless".count)) : id }

    var name: String { PaperSize.names[baseID] ?? fallbackName }

    var dimensions: String {
        let metric = !baseID.hasSuffix("in")
        let mmW = width / 72 * 25.4, mmH = height / 72 * 25.4
        return metric
            ? "\(Int(mmW.rounded())) × \(Int(mmH.rounded())) mm"
            : "\(Self.trim(width / 72)) × \(Self.trim(height / 72)) in"
    }

    private var fallbackName: String {
        let parts = baseID.split(separator: "_")
        guard parts.count >= 2 else { return baseID }
        return parts[1].replacingOccurrences(of: "-", with: " ").capitalized
    }

    private static func trim(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    static let names: [String: String] = [
        "iso_a3_297x420mm": "A3", "iso_a4_210x297mm": "A4", "iso_a5_148x210mm": "A5", "iso_a6_105x148mm": "A6",
        "iso_b5_176x250mm": "B5 (ISO)", "jis_b5_182x257mm": "B5 (JIS)",
        "na_letter_8.5x11in": "US Letter", "na_legal_8.5x14in": "US Legal", "na_executive_7.25x10.5in": "Executive",
        "na_invoice_5.5x8.5in": "Statement", "na_foolscap_8.5x13in": "Foolscap", "na_govt-letter_8x10in": "8 × 10 in",
        "na_index-4x6_4x6in": "4 × 6 in", "na_5x7_5x7in": "5 × 7 in", "na_index-5x8_5x8in": "5 × 8 in",
        "oe_photo-l_3.5x5in": "3.5 × 5 in", "om_small-photo_100x150mm": "10 × 15 cm",
        "jpn_hagaki_100x148mm": "Postcard", "jpn_oufuku_148x200mm": "Double postcard",
        "jpn_chou3_120x235mm": "Envelope Chou 3", "jpn_chou4_90x205mm": "Envelope Chou 4",
        "na_number-10_4.125x9.5in": "Envelope #10", "iso_dl_110x220mm": "Envelope DL", "iso_c6_114x162mm": "Envelope C6",
    ]

    static let common = ["iso_a4_210x297mm", "na_letter_8.5x11in", "iso_a5_148x210mm", "om_small-photo_100x150mm",
                         "na_index-4x6_4x6in", "na_5x7_5x7in", "na_legal_8.5x14in"]

    static let a4 = PaperSize(id: "iso_a4_210x297mm", width: 595.28, height: 841.89, left: 8.4, bottom: 8.4, right: 8.4, top: 8.4)
}

struct MediaType: Identifiable, Hashable {
    let id: String
    var name: String {
        switch id {
        case "auto", "any": return "Automatic"
        case "stationery": return "Plain paper"
        case "stationery-lightweight": return "Light paper"
        case "photographic-glossy": return "Glossy photo paper"
        case "photographic-matte": return "Matte photo paper"
        case "photographic": return "Photo paper"
        case "envelope": return "Envelope"
        case "cardstock": return "Card stock"
        case "labels": return "Labels"
        default:
            let bare = id.replacingOccurrences(of: "com.hp-", with: "HP ").replacingOccurrences(of: "com.", with: "")
            return bare.replacingOccurrences(of: "-", with: " ")
        }
    }
}

/// What a queue supports, plus live data the printer itself reports.
struct PrinterDetails: Hashable {
    var papers: [PaperSize] = []
    var mediaTypes: [MediaType] = []
    var supportsDuplex = false
    var supportsColor = true
    var defaultSides = "one-sided"
    var defaultPaperID: String?
}

struct DeviceReport: Hashable {
    var loadedPaperID: String?
    var loadedMediaType: String?
    var trayLevel: Int?
    var firmware: String?
    var webPage: URL?
    var supplies: [Supply] = []
}

enum JobState: Int {
    case pending = 3, held, processing, stopped, canceled, aborted, completed

    var isActive: Bool { rawValue < JobState.canceled.rawValue }
    var label: String {
        switch self {
        case .pending: return "Waiting"
        case .held: return "On hold"
        case .processing: return "Printing"
        case .stopped: return "Stopped"
        case .canceled: return "Cancelled"
        case .aborted: return "Failed"
        case .completed: return "Printed"
        }
    }
}

struct PrintJob: Identifiable, Hashable {
    let id: Int
    let printerID: String
    let title: String
    let state: JobState
    let created: Date
    let finished: Date?
}
