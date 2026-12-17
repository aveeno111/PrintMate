import Foundation
import CUPS

enum PrintError: LocalizedError {
    case submit(String)
    case cancel(String)
    case resume(String)
    case document(String)

    var errorDescription: String? {
        switch self {
        case .submit(let m): return "The job could not be sent. \(m)"
        case .cancel(let m): return "The job could not be cancelled. \(m)"
        case .resume(let m): return "The printer could not be resumed. \(m)"
        case .document(let m): return m
        }
    }
}

/// Talks to the macOS print system. Every call blocks, so each runs on a private queue.
final class CUPSService: @unchecked Sendable {
    static let shared = CUPSService()
    private let spooler = DispatchQueue(label: "app.printmate.cups")
    /// Separate, because a sleeping printer can take seconds to answer.
    private let device = DispatchQueue(label: "app.printmate.device")

    private func run<T>(on queue: DispatchQueue, _ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            queue.async { c.resume(with: Result(catching: work)) }
        }
    }

    // MARK: Printers

    func printers() async -> [Printer] {
        (try? await run(on: spooler) {
            var dests: UnsafeMutablePointer<cups_dest_t>?
            let count = cupsGetDests2(nil, &dests)
            defer { cupsFreeDests(count, dests) }
            guard let dests else { return [] }
            return (0..<Int(count)).compactMap { i -> Printer? in
                let d = dests[i]
                // Network printers that were never added show up here too. Listing only
                // configured queues keeps the picker to printers the user chose.
                guard d.instance == nil, Self.option("printer-uri-supported", d) != nil else { return nil }
                let id = String(cString: d.name)
                let info = Self.option("printer-info", d) ?? id
                return Printer(
                    id: id,
                    name: Self.cleanName(info),
                    model: (Self.option("printer-make-and-model", d) ?? "").replacingOccurrences(of: "-AirPrint", with: ""),
                    location: Self.option("printer-location", d) ?? "",
                    isDefault: d.is_default != 0,
                    state: PrinterState(ipp: Int(Self.option("printer-state", d) ?? "") ?? 3),
                    reasons: Self.list(Self.option("printer-state-reasons", d)).filter { $0 != "none" },
                    isAcceptingJobs: Self.option("printer-is-accepting-jobs", d) != "false",
                    deviceURI: Self.option("device-uri", d) ?? "",
                    supplies: Self.supplies(
                        names: Self.list(Self.option("marker-names", d)),
                        colors: Self.list(Self.option("marker-colors", d)),
                        levels: Self.list(Self.option("marker-levels", d)).map { Int($0) ?? -1 },
                        lows: Self.list(Self.option("marker-low-levels", d)).map { Int($0) ?? 0 },
                        types: Self.list(Self.option("marker-types", d)))
                )
            }
        }) ?? []
    }

    func details(for printerID: String) async -> PrinterDetails? {
        try? await run(on: spooler) {
            guard let dest = cupsGetNamedDest(nil, printerID, nil) else { throw PrintError.document("Printer not found.") }
            defer { cupsFreeDests(1, dest) }
            guard let info = cupsCopyDestInfo(nil, dest) else { throw PrintError.document("No printer info.") }
            defer { cupsFreeDestInfo(info) }

            var out = PrinterDetails()
            for i in 0..<cupsGetDestMediaCount(nil, dest, info, 0) {
                var size = cups_size_t()
                guard cupsGetDestMediaByIndex(nil, dest, info, i, 0, &size) != 0 else { continue }
                let name = withUnsafeBytes(of: &size.media) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                guard !name.hasPrefix("custom_") else { continue }
                func pt(_ v: Int32) -> Double { Double(v) / 2540 * 72 }
                out.papers.append(PaperSize(id: name, width: pt(size.width), height: pt(size.length),
                                            left: pt(size.left), bottom: pt(size.bottom), right: pt(size.right), top: pt(size.top)))
            }
            let rank = Dictionary(uniqueKeysWithValues: PaperSize.common.enumerated().map { ($1, $0) })
            out.papers.sort { (rank[$0.baseID] ?? 99, $0.name) < (rank[$1.baseID] ?? 99, $1.name) }

            out.mediaTypes = Self.strings(cupsFindDestSupported(nil, dest, info, "media-type"))
                .map { MediaType(id: $0) }
            out.supportsDuplex = cupsCheckDestSupported(nil, dest, info, "sides", "two-sided-long-edge") != 0
            out.supportsColor = cupsCheckDestSupported(nil, dest, info, "print-color-mode", "color") != 0
            out.defaultSides = Self.strings(cupsFindDestDefault(nil, dest, info, "sides")).first ?? "one-sided"
            out.defaultPaperID = Self.strings(cupsFindDestDefault(nil, dest, info, "media")).first
            return out
        }
    }

    /// Asks the printer itself (not the local queue) what paper is loaded and how full its supplies are.
    func report(for printerID: String) async -> DeviceReport? {
        try? await run(on: device) {
            guard let dest = cupsGetNamedDest(nil, printerID, nil) else { throw PrintError.document("Printer not found.") }
            defer { cupsFreeDests(1, dest) }
            var resource = [CChar](repeating: 0, count: 1024)
            guard let http = cupsConnectDest(dest, UInt32(CUPS_DEST_FLAGS_DEVICE), 5000, nil, &resource, resource.count, nil, nil) else {
                throw PrintError.document("Printer did not answer.")
            }
            defer { httpClose(http) }
            let uri = Self.option("resolved-device-uri", dest.pointee) ?? "ipp://localhost/ipp/print"
            let request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES)
            ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", nil, uri)
            guard let response = cupsDoRequest(http, request, resource) else { throw PrintError.document("No answer.") }
            defer { ippDelete(response) }

            func values(_ name: String) -> [String] { Self.strings(ippFindAttribute(response, name, IPP_TAG_ZERO)) }
            func ints(_ name: String) -> [Int] {
                guard let a = ippFindAttribute(response, name, IPP_TAG_ZERO) else { return [] }
                return (0..<ippGetCount(a)).map { Int(ippGetInteger(a, $0)) }
            }

            var out = DeviceReport()
            out.loadedPaperID = values("media-ready").first
            if let ready = ippFindAttribute(response, "media-col-ready", IPP_TAG_ZERO), ippGetCount(ready) > 0,
               let col = ippGetCollection(ready, 0) {
                out.loadedMediaType = Self.strings(ippFindAttribute(col, "media-type", IPP_TAG_ZERO)).first
            }
            if let tray = ippFindAttribute(response, "printer-input-tray", IPP_TAG_ZERO) {
                var length: Int32 = 0
                if let raw = ippGetOctetString(tray, 0, &length) {
                    let text = String(decoding: UnsafeRawBufferPointer(start: raw, count: Int(length)), as: UTF8.self)
                    var fields: [String: String] = [:]
                    for part in text.split(separator: ";") {
                        let kv = part.split(separator: "=", maxSplits: 1)
                        if kv.count == 2 { fields[String(kv[0])] = String(kv[1]) }
                    }
                    if let level = Int(fields["level"] ?? ""), level >= 0 {
                        if fields["unit"] == "percent" {
                            out.trayLevel = min(level, 100)
                        } else if let cap = Int(fields["maxcapacity"] ?? ""), cap > 0 {
                            out.trayLevel = min(level * 100 / cap, 100)
                        }
                    }
                }
            }
            out.firmware = values("printer-firmware-string-version").first
            out.webPage = values("printer-more-info").first.flatMap { URL(string: $0) }
            out.supplies = Self.supplies(names: values("marker-names"), colors: values("marker-colors"),
                                         levels: ints("marker-levels"), lows: ints("marker-low-levels"), types: values("marker-types"))
            return out
        }
    }

    func resume(_ printerID: String) async throws {
        try await run(on: spooler) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/cupsenable")
            p.arguments = ["--", printerID]
            let pipe = Pipe()
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            try p.run()
            let message = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            if p.terminationStatus != 0 { throw PrintError.resume(message.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    // MARK: Jobs

    func submit(file: URL, title: String, to printerID: String, options: [String: String]) async throws -> Int {
        try await run(on: spooler) {
            var count: Int32 = 0
            var opts: UnsafeMutablePointer<cups_option_t>?
            for (k, v) in options { count = cupsAddOption(k, v, count, &opts) }
            defer { cupsFreeOptions(count, opts) }
            let id = cupsPrintFile2(nil, printerID, file.path, title, count, opts)
            guard id > 0 else { throw PrintError.submit(Self.lastError) }
            return Int(id)
        }
    }

    func jobs() async -> [PrintJob] {
        (try? await run(on: spooler) {
            var raw: UnsafeMutablePointer<cups_job_t>?
            let count = cupsGetJobs2(nil, &raw, nil, 1, CUPS_WHICHJOBS_ALL)
            guard count > 0, let raw else { return [] }
            defer { cupsFreeJobs(count, raw) }
            return (0..<Int(count)).map { i in
                let j = raw[i]
                return PrintJob(id: Int(j.id), printerID: String(cString: j.dest),
                                title: j.title.map { String(cString: $0) } ?? "Untitled",
                                state: JobState(rawValue: Int(j.state.rawValue)) ?? .pending,
                                created: Date(timeIntervalSince1970: TimeInterval(j.creation_time)),
                                finished: j.completed_time > 0 ? Date(timeIntervalSince1970: TimeInterval(j.completed_time)) : nil)
            }
            .sorted { $0.id > $1.id }
        }) ?? []
    }

    func cancel(_ job: PrintJob) async throws {
        try await run(on: spooler) {
            let status = cupsCancelJob2(nil, job.printerID, Int32(job.id), 0)
            // Anything from 0x0400 up is an IPP error.
            if status.rawValue >= 0x0400 { throw PrintError.cancel(Self.lastError) }
        }
    }

    // MARK: Parsing

    private static var lastError: String { cupsLastErrorString().map { String(cString: $0) } ?? "" }

    private static func option(_ name: String, _ d: cups_dest_t) -> String? {
        cupsGetOption(name, d.num_options, d.options).map { String(cString: $0) }
    }

    private static func strings(_ attr: OpaquePointer?) -> [String] {
        guard let attr else { return [] }
        return (0..<ippGetCount(attr)).compactMap { i in ippGetString(attr, i, nil).map { String(cString: $0) } }
    }

    /// Splits a CUPS option list, honouring backslash escapes and quotes.
    static func list(_ text: String?) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        var out: [String] = [], current = "", escaped = false, quote: Character?
        for ch in text {
            if escaped { current.append(ch); escaped = false }
            else if ch == "\\" { escaped = true }
            else if let q = quote { if ch == q { quote = nil } else { current.append(ch) } }
            else if ch == "\"" || ch == "'" { quote = ch }
            else if ch == "," { out.append(current); current = "" }
            else { current.append(ch) }
        }
        out.append(current)
        return out
    }

    static func supplies(names: [String], colors: [String], levels: [Int], lows: [Int], types: [String]) -> [Supply] {
        names.indices.compactMap { i in
            // Waste tanks and the like fill up instead of running out, so leave them out.
            if types.indices.contains(i), types[i].lowercased().contains("waste") { return nil }
            let hex = colors.indices.contains(i) ? colors[i] : ""
            let parts = hex.split(separator: "#").map { "#" + $0 }
            let level = levels.indices.contains(i) ? levels[i] : -1
            return Supply(name: supplyName(names[i]), colors: parts.isEmpty ? ["#808080"] : parts,
                          level: level >= 0 ? min(level, 100) : nil, lowLevel: lows.indices.contains(i) ? lows[i] : 0)
        }
    }

    private static func supplyName(_ raw: String) -> String {
        let words = raw.split(separator: " ").filter { !["cartridge", "ink", "toner", "tank", "supply"].contains($0.lowercased()) }
        let name = words.joined(separator: " ")
        let base = name.isEmpty ? raw : name
        return base.prefix(1).uppercased() + base.dropFirst()
    }

    /// Drops the trailing noise from names like "HP Smart Tank 7600 series [1A2B3C]".
    static func cleanName(_ info: String) -> String {
        info.replacingOccurrences(of: #"( series)?\s*(\[[0-9A-Fa-f]{4,12}\])?$"#, with: "", options: .regularExpression)
    }
}
