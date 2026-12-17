import Foundation

enum ScanError: LocalizedError {
    case unreachable, busy, stopped, feederEmpty, feederProblem, rejected(Int), noPages, badPage

    var errorDescription: String? {
        switch self {
        case .unreachable: return "The scanner did not answer. Check that it is switched on and on the same network as this Mac."
        case .busy: return "The scanner is busy. Wait for it to finish, then try again."
        case .stopped: return "The scanner has stopped. Check its screen for a message, and look for an open cover, then try again."
        case .feederEmpty: return "The feeder is empty. Load pages face up, or switch the source to Glass."
        case .feederProblem: return "The scanner reports a problem with the feeder. Check it for a paper jam or an open cover, then try again."
        case .rejected(let code): return "The scanner refused these settings (code \(code)). Try a lower resolution or a different size."
        case .noPages: return "The scan ended without sending a page."
        case .badPage: return "The scanner sent a page that could not be read."
        }
    }
}

/// A client for eSCL, the driverless scanning standard also known as AirScan.
final class ESCLClient: NSObject, URLSessionDelegate, @unchecked Sendable {
    let scanner: Scanner
    private var session: URLSession!

    init(scanner: Scanner) {
        self.scanner = scanner
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 180
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func close() { session.finishTasksAndInvalidate() }

    /// Scanners that only offer HTTPS use a self-signed certificate. Accept it for this scanner's host alone.
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == scanner.baseURL.host(),
           let trust = space.serverTrust {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.performDefaultHandling, nil)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ScanError.unreachable }
            return (data, http)
        } catch let error as URLError where error.code != .cancelled {
            throw ScanError.unreachable
        }
    }

    private func document(_ path: String) async throws -> XMLDocument {
        var request = URLRequest(url: scanner.baseURL.appendingPathComponent(path))
        request.timeoutInterval = 10
        let (data, http) = try await send(request)
        guard http.statusCode == 200, let xml = try? XMLDocument(data: data) else { throw ScanError.unreachable }
        return xml
    }

    func capabilities() async throws -> ScannerCaps {
        let xml = try await document("ScannerCapabilities")
        func texts(_ node: XMLNode, _ path: [String]) -> [String] {
            let query = ".//" + path.map { "*[local-name()='\($0)']" }.joined(separator: "//")
            return ((try? node.nodes(forXPath: query)) ?? []).compactMap(\.stringValue)
        }
        func caps(_ name: String) -> ScanSourceCaps? {
            guard let node = try? xml.nodes(forXPath: "//*[local-name()='\(name)']").first else { return nil }
            var c = ScanSourceCaps()
            if let w = texts(node, ["MaxWidth"]).first.flatMap({ Int($0) }) { c.maxWidth = w }
            if let h = texts(node, ["MaxHeight"]).first.flatMap({ Int($0) }) { c.maxHeight = h }
            var found = Set(texts(node, ["DiscreteResolution", "XResolution"]).compactMap { Int($0) })
            if found.isEmpty, let low = texts(node, ["XResolutionRange", "Min"]).first.flatMap({ Int($0) }),
               let high = texts(node, ["XResolutionRange", "Max"]).first.flatMap({ Int($0) }) {
                found = Set([75, 100, 150, 200, 300, 400, 600, 1200].filter { (low...max(low, high)).contains($0) })
            }
            if !found.isEmpty { c.resolutions = found.sorted() }
            let modes = Set(texts(node, ["ColorMode"]))
            if !modes.isEmpty { c.colorModes = modes.sorted() }
            return c
        }
        var out = ScannerCaps()
        out.version = texts(xml, ["Version"]).first ?? "2.0"
        out.glass = caps("PlatenInputCaps")
        out.feeder = caps("AdfSimplexInputCaps") ?? caps("AdfDuplexInputCaps")
        out.feederDuplex = caps("AdfDuplexInputCaps") != nil
        return out
    }

    func status() async throws -> ScannerStatus {
        let xml = try await document("ScannerStatus")
        // The jobs list has its own state fields, so read only the top level.
        func child(_ name: String) -> String? {
            xml.rootElement()?.children?.first { $0.localName == name }?.stringValue
        }
        var out = ScannerStatus()
        let state = child("State") ?? "Idle"
        out.isIdle = state == "Idle"
        out.isStopped = state == "Stopped"
        switch child("AdfState") {
        case nil: out.feeder = .unknown
        case "ScannerAdfEmpty": out.feeder = .empty
        case "ScannerAdfLoaded", "ScannerAdfProcessing": out.feeder = .loaded
        default: out.feeder = .problem
        }
        return out
    }

    /// Why a scanner that is not idle cannot scan. A jammed feeder stops the glass too.
    private static func reason(_ status: ScannerStatus) -> ScanError {
        guard status.isStopped else { return .busy }
        return status.feeder == .problem ? .feederProblem : .stopped
    }

    /// Runs one scan, handing over each page as it arrives. Cancelling the task cancels the scan.
    func scan(_ settings: ScanSettings, caps: ScannerCaps, onPage: @Sendable (Data) async throws -> Void) async throws {
        let status = try await status()
        guard status.isIdle else { throw Self.reason(status) }
        if settings.source == .feeder {
            if status.feeder == .empty { throw ScanError.feederEmpty }
            if status.feeder == .problem { throw ScanError.feederProblem }
        }

        var request = URLRequest(url: scanner.baseURL.appendingPathComponent("ScanJobs"))
        request.httpMethod = "POST"
        request.setValue("text/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.body(settings, caps: caps).utf8)
        let (_, response) = try await send(request)
        switch response.statusCode {
        case 201: break
        case 503: throw Self.reason(try await self.status())
        case 409 where settings.source == .feeder: throw ScanError.feederEmpty
        default: throw ScanError.rejected(response.statusCode)
        }
        // Printers sometimes put "localhost" or a stale address here, so keep only the job's path.
        guard let location = response.value(forHTTPHeaderField: "Location"),
              let path = URL(string: location)?.path(percentEncoded: true),
              let job = URL(string: path, relativeTo: scanner.baseURL)?.absoluteURL else { throw ScanError.rejected(201) }

        do {
            var received = 0, waits = 0
            while true {
                try Task.checkCancellation()
                let (data, http) = try await send(URLRequest(url: job.appendingPathComponent("NextDocument")))
                if http.statusCode == 200 {
                    guard !data.isEmpty else { throw ScanError.badPage }
                    try await onPage(data)
                    received += 1
                    waits = 0
                    // Glass scans have exactly one page, so don't ask for another.
                    if settings.source == .glass {
                        await finish(job)
                        return
                    }
                } else if http.statusCode == 503, waits < 120 {
                    waits += 1
                    try await Task.sleep(for: .seconds(1))
                } else if http.statusCode == 404 || http.statusCode == 410 {
                    if received == 0 { throw ScanError.noPages }
                    let ended = try? await self.status()
                    if ended?.feeder == .problem { throw ScanError.feederProblem }
                    return
                } else {
                    throw ScanError.rejected(http.statusCode)
                }
            }
        } catch {
            await finish(job)
            throw error
        }
    }

    /// Releases the job so the scanner is free again. Detached, because this also runs after a cancel.
    private func finish(_ job: URL) async {
        var request = URLRequest(url: job)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 10
        let session = session!, stop = request
        await Task.detached { _ = try? await session.data(for: stop) }.value
    }

    static func body(_ s: ScanSettings, caps: ScannerCaps) -> String {
        let area = caps[s.source] ?? ScanSourceCaps()
        let width = s.size.width == 0 ? area.maxWidth : min(s.size.width, area.maxWidth)
        let height = s.size.height == 0 ? area.maxHeight : min(s.size.height, area.maxHeight)
        let duplex = s.source == .feeder ? "<scan:Duplex>\(s.duplex && caps.feederDuplex)</scan:Duplex>" : ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
        <pwg:Version>\(caps.version)</pwg:Version>
        <pwg:ScanRegions><pwg:ScanRegion>
        <pwg:ContentRegionUnits>escl:ThreeHundredthsOfInches</pwg:ContentRegionUnits>
        <pwg:XOffset>0</pwg:XOffset><pwg:YOffset>0</pwg:YOffset>
        <pwg:Width>\(width)</pwg:Width><pwg:Height>\(height)</pwg:Height>
        </pwg:ScanRegion></pwg:ScanRegions>
        <pwg:InputSource>\(s.source == .glass ? "Platen" : "Feeder")</pwg:InputSource>
        <scan:ColorMode>\(s.color ? "RGB24" : "Grayscale8")</scan:ColorMode>
        <pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>
        <scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>
        <scan:XResolution>\(s.dpi)</scan:XResolution><scan:YResolution>\(s.dpi)</scan:YResolution>
        \(duplex)
        </scan:ScanSettings>
        """
    }
}

/// Finds eSCL scanners on the local network.
@MainActor
final class ScannerBrowser: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    private let plain = NetServiceBrowser(), secure = NetServiceBrowser()
    private var services: Set<NetService> = []
    private var found: [String: Scanner] = [:]
    var onChange: ([Scanner]) -> Void = { _ in }

    func start() {
        #if DEBUG
        // Lets the scan flow be tested against a stand-in scanner.
        if let text = ProcessInfo.processInfo.environment["PRINTMATE_TEST_SCANNER"], let url = URL(string: text) {
            onChange([Scanner(id: "test", name: "Test Scanner", baseURL: url, uuid: nil)])
            return
        }
        #endif
        for browser in [plain, secure] {
            browser.delegate = self
            search(browser)
        }
    }

    private func search(_ browser: NetServiceBrowser) {
        browser.searchForServices(ofType: browser === plain ? "_uscan._tcp." : "_uscans._tcp.", inDomain: "local.")
    }

    /// Usually means local network access has not been allowed yet, so keep trying until it is.
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        Task {
            try? await Task.sleep(for: .seconds(5))
            search(browser)
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.insert(service)
        service.delegate = self
        service.resolve(withTimeout: 10)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.remove(service)
        found[service.type + service.name] = nil
        publish()
    }

    func netServiceDidResolveAddress(_ service: NetService) {
        guard let host = service.hostName else { return }
        var txt: [String: String] = [:]
        if let data = service.txtRecordData() {
            for (k, v) in NetService.dictionary(fromTXTRecord: data) { txt[k.lowercased()] = String(decoding: v, as: UTF8.self) }
        }
        var url = URLComponents()
        url.scheme = service.type.hasPrefix("_uscans") ? "https" : "http"
        url.host = host.hasSuffix(".") ? String(host.dropLast()) : host
        url.port = service.port
        url.path = "/" + (txt["rs"] ?? "eSCL").trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/"
        guard let base = url.url else { return }
        found[service.type + service.name] = Scanner(id: service.name, name: CUPSService.cleanName(txt["ty"] ?? service.name),
                                                     baseURL: base, uuid: txt["uuid"]?.lowercased())
        publish()
    }

    /// The same device usually advertises twice. Keep one entry each, preferring plain HTTP.
    private func publish() {
        var unique: [String: Scanner] = [:]
        for s in found.values where unique[s.id] == nil || s.baseURL.scheme == "http" { unique[s.id] = s }
        onChange(unique.values.sorted { $0.name < $1.name })
    }
}
