import Foundation
import CryptoKit

// Roundtable benchmark: automatic measures (PLAN_V3 "Measures"): computed, never judged.

// MARK: - URL fetching

public struct BenchFetchResult: Sendable, Equatable {
    public var status: Int?
    public var body: String?
    public var error: String?
    public init(status: Int?, body: String? = nil, error: String? = nil) { self.status = status; self.body = body; self.error = error }
}

/// The only network door of the benchmark. Tests inject a fake; the real one is `BenchURLFetcher`.
public protocol BenchFetching: Sendable {
    func fetch(_ url: URL) async -> BenchFetchResult
}

private struct Unchecked<T>: @unchecked Sendable { let value: T }

/// GET over https only, port 443 only: ephemeral session, no cookies, 10 s timeout, 1 MB cap, at most 3 redirects.
/// The host is resolved first (`getaddrinfo`) and refused when any address is loopback, private, link-local, CGNAT,
/// unique-local, multicast or reserved, or when the host is a numeric shortcut such as `127.1` or `2130706433`.
/// The same vetting runs again on every redirect. (URLSession resolves the name itself afterwards; a hostile DNS
/// answer that changes between the two lookups is a residual risk of this benchmark tool.)
public final class BenchURLFetcher: NSObject, BenchFetching, @unchecked Sendable {
    public static let maxBytes = 1_048_576
    public static let maxRedirects = 3
    public static let userAgent = "BeanieKit-bench"
    public typealias Resolver = @Sendable (String) -> [String]

    private let resolver: Resolver

    private final class Limiter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var redirects = 0
        let vet: @Sendable (URL) async -> Bool
        init(vet: @escaping @Sendable (URL) async -> Bool) { self.vet = vet }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            redirects += 1
            let handler = Unchecked(value: completionHandler), vet = self.vet
            guard redirects <= BenchURLFetcher.maxRedirects, let url = request.url else { completionHandler(nil); return }
            Task { handler.value(await vet(url) ? request : nil) }
        }
    }

    public init(resolver: Resolver? = nil) {
        self.resolver = resolver ?? BenchURLFetcher.systemResolve
        super.init()
    }

    // MARK: Address rules

    /// Numeric addresses `getaddrinfo` returns for a host (empty when it does not resolve).
    public static let systemResolve: Resolver = { host in
        var hints = addrinfo(); hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &head) == 0, let first = head else { return [] }
        defer { freeaddrinfo(head) }
        var out: [String] = []
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let current = node {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = current.pointee.ai_addr,
               getnameinfo(address, current.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buffer))
            }
            node = current.pointee.ai_next
        }
        return out
    }

    /// True for a globally routable IPv4 or IPv6 address written numerically.
    public static func isPublicAddress(_ text: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            let b = withUnsafeBytes(of: &v4) { Array($0) }
            return isPublicV4(b)
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, text, &v6) == 1 else { return false }
        let b = withUnsafeBytes(of: &v6) { Array($0) }
        let zeros = { (range: Range<Int>) in b[range].allSatisfy { $0 == 0 } }
        if zeros(0..<16) || (zeros(0..<15) && b[15] == 1) { return false }            // :: and ::1
        if zeros(0..<10) && b[10] == 0xff && b[11] == 0xff { return isPublicV4(Array(b[12..<16])) }   // ::ffff:a.b.c.d
        if zeros(0..<12) { return false }                                              // IPv4-compatible
        if b[0] == 0x00, b[1] == 0x64, b[2] == 0xff, b[3] == 0x9b, zeros(4..<12) { return isPublicV4(Array(b[12..<16])) }   // NAT64
        if b[0] == 0x20, b[1] == 0x02 { return isPublicV4(Array(b[2..<6])) }          // 6to4
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return false }                      // fe80::/10 link-local
        if b[0] == 0xfe && (b[1] & 0xc0) == 0xc0 { return false }                      // fec0::/10 site-local
        if (b[0] & 0xfe) == 0xfc { return false }                                      // fc00::/7 unique local
        if b[0] == 0xff { return false }                                               // multicast
        if b[0] == 0x20, b[1] == 0x01, b[2] == 0x0d, b[3] == 0xb8 { return false }    // documentation
        if b[0] == 0x20, b[1] == 0x01, b[2] == 0x00, b[3] == 0x00 { return false }    // Teredo
        if b[0] == 0x01, b[1] == 0x00, zeros(2..<8) { return false }                   // discard-only
        return true
    }

    private static func isPublicV4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        switch (b[0], b[1], b[2]) {
        case (0, _, _), (10, _, _), (127, _, _): return false
        case (100, 64...127, _): return false                 // CGNAT
        case (169, 254, _): return false
        case (172, 16...31, _): return false
        case (192, 0, 0), (192, 0, 2), (192, 168, _): return false
        case (198, 18...19, _), (198, 51, 100), (203, 0, 113): return false
        case (224...255, _, _): return false
        default: return true
        }
    }

    /// The syntactic part of the vetting (no DNS): https, port 443 only, no credentials, a host name or a
    /// canonical dotted-quad / IPv6 literal that is public. Numeric shortcuts (`127.1`, `0x7f.1`, `2130706433`) are refused.
    public static func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, var host = url.host?.lowercased(), !host.isEmpty else { return false }
        host = host.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        while host.hasSuffix(".") { host.removeLast() }
        if host.isEmpty { return false }
        if host.contains(":") { return isPublicAddress(host) }
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.hasSuffix(".internal") { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last, !last.isEmpty else { return false }
        let numeric = last.allSatisfy(\.isNumber) || last.hasPrefix("0x")
        if numeric {
            let canonical = labels.count == 4 && labels.allSatisfy { part in
                part.count <= 3 && part.allSatisfy(\.isNumber) && (part == "0" || !part.hasPrefix("0")) && (Int(part) ?? 256) < 256
            }
            return canonical && isPublicAddress(host)
        }
        return true
    }

    private func isLiteral(_ host: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        return inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host, &v6) == 1
    }

    /// `allowed` plus DNS: every address the host resolves to must be public.
    public func vetted(_ url: URL) async -> Bool {
        guard Self.allowed(url), var host = url.host?.lowercased() else { return false }
        host = host.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        while host.hasSuffix(".") { host.removeLast() }
        if isLiteral(host) { return true }
        let resolver = self.resolver
        let addresses = await Task.detached { resolver(host) }.value
        return !addresses.isEmpty && addresses.allSatisfy(Self.isPublicAddress)
    }

    public func fetch(_ url: URL) async -> BenchFetchResult {
        guard await vetted(url) else { return BenchFetchResult(status: nil, error: "Only public https addresses on port 443 are fetched.") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10; configuration.timeoutIntervalForResource = 10
        configuration.httpCookieStorage = nil; configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never; configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "GET"; request.httpShouldHandleCookies = false
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let limiter = Limiter(vet: { [self] in await self.vetted($0) })
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: limiter)
            guard let http = response as? HTTPURLResponse else { return BenchFetchResult(status: nil, error: "Not an HTTP response.") }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count >= Self.maxBytes { break }
            }
            return BenchFetchResult(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        } catch {
            return BenchFetchResult(status: nil, error: (error as NSError).localizedDescription)
        }
    }
}

/// Stored fetch results (`<out>/fetch-cache/<sha256 of the URL>.json`): a re-measure reuses them instead of the network
/// unless `refetch` is set. With no live fetcher it answers from the cache only.
public struct BenchFetchCache: BenchFetching {
    struct Entry: Codable { var url: String; var status: Int?; var error: String?; var body: String? }
    let live: (any BenchFetching)?
    let directory: URL
    let refetch: Bool
    /// URLs already refetched in this process: `refetch` fetches each URL once, not once per document.
    let log: Log

    public final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var seen = Set<String>()
        public init() {}
        func first(_ url: String) -> Bool { lock.lock(); defer { lock.unlock() }; return seen.insert(url).inserted }
    }

    public init(live: (any BenchFetching)?, directory: URL, refetch: Bool = false, log: Log = Log()) {
        self.live = live; self.directory = directory; self.refetch = refetch; self.log = log
    }

    private func file(_ url: String) -> URL {
        let hash = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".json")
    }
    private func read(_ url: String) -> Entry? {
        guard let data = try? Data(contentsOf: file(url)), let entry = try? JSONDecoder().decode(Entry.self, from: data), entry.url == url else { return nil }
        return entry
    }
    private func write(_ entry: Entry) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entry) { try? data.write(to: file(entry.url), options: .atomic) }
    }
    /// Keeps a status from an older run (no page text) so a re-measure need not fetch it again.
    func seed(url: String, status: Int?, error: String?) {
        guard read(url) == nil else { return }
        write(Entry(url: url, status: status, error: error, body: nil))
    }

    public func fetch(_ url: URL) async -> BenchFetchResult {
        if !(refetch && log.first(url.absoluteString)), let hit = read(url.absoluteString) { return BenchFetchResult(status: hit.status, body: hit.body, error: hit.error) }
        guard let live else { return BenchFetchResult(status: nil, error: "Not fetched (offline).") }
        let reply = await live.fetch(url)
        write(Entry(url: url.absoluteString, status: reply.status, error: reply.error, body: reply.body))
        return reply
    }
}

// MARK: - Records

public struct BenchCitation: Codable, Equatable, Sendable {
    public var url: String
    public var status: Int?
    public var resolved: Bool
    /// Quoted strings the document puts next to this URL (same line, nearest URL).
    public var quotes: Int
    public var quotesFound: Int
    /// Resolved (2xx). Quotes are reported separately (`quotes`, `quotesFound`).
    public var valid: Bool
    public var note: String?
    /// False when the page text was not available, so the quotes could not be checked. Nil in older results.
    public var quotesChecked: Bool?
}

public struct BenchConstraintResult: Codable, Equatable, Sendable {
    public var text: String
    public var passed: Bool
}

/// One provider call as the benchmark counts it.
public struct BenchCall: Codable, Equatable, Sendable {
    public var provider: TableProvider
    public var model: String
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var tokens: Int?
    public var costUSD: Double?
    public var seconds: Double
    public var reused: Bool
    public init(provider: TableProvider, model: String, inputTokens: Int? = nil, outputTokens: Int? = nil,
                tokens: Int? = nil, costUSD: Double? = nil, seconds: Double = 0, reused: Bool = false) {
        self.provider = provider; self.model = model; self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.tokens = tokens; self.costUSD = costUSD; self.seconds = seconds; self.reused = reused
    }
    init(_ call: TableCall) {
        self.init(provider: call.provider, model: call.requestedModel, inputTokens: call.inputTokens, outputTokens: call.outputTokens,
                  tokens: call.tokens, costUSD: call.costUSD, seconds: call.seconds, reused: call.reused == true)
    }
    var asReused: BenchCall { var c = self; c.reused = true; return c }
}

public struct BenchMeasures: Codable, Equatable, Sendable {
    public var words: Int
    public var flawsTotal: Int
    public var flawsFound: [String]
    /// Nil when the task plants no flaws.
    public var flawRecall: Double?
    /// Findings the document marks as defects that match no planted flaw: not computable cleanly, so always nil ("n/a").
    public var falseAlarms: Int?
    /// URLs the document cites, read from its text only (the same for every arm).
    public var cited: Int
    /// Cited URLs that answered 2xx.
    public var citationsValid: Int
    /// Resolve share: resolved / cited. Nil when nothing was cited or fetching was off.
    public var citationShare: Double?
    public var citationsChecked: Bool
    public var citations: [BenchCitation]
    public var constraints: [BenchConstraintResult]
    public var constraintsPassed: Int
    /// Calls this arm made (a reused draft or a forked run's earlier stages are not included).
    public var calls: Int
    public var reusedCalls: Int
    public var callsByProvider: [String: Int]
    public var claudeMessages: Int
    public var codexMessages: Int
    public var tokens: Int
    public var usageUnknown: Bool
    public var openRouterUSD: Double
    public var seconds: Double
    /// Same as `citationShare`; named for the RESULTS column.
    public var resolveShare: Double? = nil
    /// Quoted strings found next to a URL whose page text was available, and how many of them the page contains.
    public var quoted: Int? = nil
    public var quotesFound: Int? = nil
    public var quoteShare: Double? = nil
    /// Own plus reused: what the arm would cost run alone (nil in results made before this field existed).
    public var standaloneCalls: Int? = nil
    public var standaloneTokens: Int? = nil
    public var standaloneOpenRouterUSD: Double? = nil
    public var standaloneSeconds: Double? = nil

    public var constraintsTotal: Int { constraints.count }
}

// MARK: - Computation

public enum BenchMeasure {
    /// Lower-case, curly quotes straightened, HTML tags and script/style blocks removed, entities decoded, whitespace collapsed.
    public static func normalize(_ text: String) -> String {
        var s = text
        for pattern in [#"(?is)<script\b.*?</script>"#, #"(?is)<style\b.*?</style>"#, #"(?s)<!--.*?-->"#, #"(?s)<[^>]*>"#] {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let entities = ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">",
                        "&rsquo;": "'", "&lsquo;": "'", "&ldquo;": "\"", "&rdquo;": "\"", "&ndash;": "-", "&mdash;": "-"]
        for (entity, value) in entities { s = s.replacingOccurrences(of: entity, with: value) }
        for (curly, plain) in [("\u{2019}", "'"), ("\u{2018}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2013}", "-"), ("\u{2014}", "-"), ("\u{00A0}", " ")] {
            s = s.replacingOccurrences(of: curly, with: plain)
        }
        return s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// Every http(s) URL in the text with its range, trailing punctuation trimmed.
    static func urlMatches(in text: String) -> [(url: String, range: NSRange)] {
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s<>"'\]\[`\u201C\u201D]+"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            var url = ns.substring(with: match.range)
            while let last = url.last, ".,;:!?)*_>}".contains(last) {
                if last == ")", url.filter({ $0 == "(" }).count >= url.filter({ $0 == ")" }).count { break }
                url.removeLast()
            }
            guard !url.isEmpty else { return nil }
            return (url, NSRange(location: match.range.location, length: (url as NSString).length))
        }
    }

    /// Every http(s) URL in the text, trailing punctuation trimmed, first-seen order, no duplicates.
    public static func urls(in text: String) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for match in urlMatches(in: text) where seen.insert(match.url).inserted { out.append(match.url) }
        return out
    }

    /// Quoted strings (10 to 300 characters, straight or curly quotes) that share a line with a URL, each attached to the
    /// nearest URL before it on that line, else the first URL after it. The same rule for every arm.
    public static func quotes(in text: String) -> [String: [String]] {
        guard let quote = try? NSRegularExpression(pattern: #"["\u201C]([^"\u201C\u201D\n]{10,300})["\u201D]"#) else { return [:] }
        var out: [String: [String]] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            let links = urlMatches(in: line)
            guard !links.isEmpty else { continue }
            let ns = line as NSString
            for match in quote.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                let position = match.range.location
                let before = links.last { $0.range.location + $0.range.length <= position }
                guard let owner = before ?? links.first(where: { $0.range.location >= position }) else { continue }
                out[owner.url, default: []].append(ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return out
    }

    public static func checkConstraints(_ constraints: [BenchConstraint], in document: String) -> [BenchConstraintResult] {
        let lower = document.lowercased(), words = wordCount(document)
        return constraints.map { constraint in
            let value = constraint.check.value
            let passed: Bool
            switch constraint.check.kind {
            case .maxWords: passed = Int(value).map { words <= $0 } ?? false
            case .mustMention: passed = lower.contains(value.lowercased())
            case .mustNotMention: passed = !lower.contains(value.lowercased())
            }
            return BenchConstraintResult(text: constraint.text, passed: passed)
        }
    }

    public static func foundFlaws(_ flaws: [BenchFlaw], in document: String) -> [String] {
        let lower = document.lowercased()
        return flaws.filter { flaw in flaw.detect.contains { $0.matches(lowercased: lower) } }.map(\.id)
    }

    static let maxCitations = 40

    /// A quote matches when the normalised page contains it; an ellipsis splits it into parts that must each appear.
    static func pageContains(_ page: String, quote: String) -> Bool {
        let parts = normalize(quote).replacingOccurrences(of: "\u{2026}", with: "...").components(separatedBy: "...")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 6 }
        if parts.isEmpty { return page.contains(normalize(quote)) }
        return parts.allSatisfy { page.contains($0) }
    }

    /// Fetches each URL the document text cites once. Resolved = 2xx; quotes are checked separately, only where the page text exists.
    public static func citations(document: String, fetcher: any BenchFetching) async -> [BenchCitation] {
        let quoted = quotes(in: document)
        var results: [BenchCitation] = []
        for url in urls(in: document).prefix(maxCitations) {
            let attached = quoted[url] ?? []
            guard let parsed = URL(string: url), parsed.scheme?.lowercased() == "https" else {
                results.append(BenchCitation(url: url, status: nil, resolved: false, quotes: attached.count, quotesFound: 0, valid: false,
                                             note: "Not an https address; not fetched.", quotesChecked: false))
                continue
            }
            let reply = await fetcher.fetch(parsed)
            let resolved = reply.status.map { (200...299).contains($0) } ?? false
            var found = 0
            var checked = false
            if resolved, !attached.isEmpty, let body = reply.body {
                let page = normalize(body)
                found = attached.filter { pageContains(page, quote: $0) }.count
                checked = true
            }
            var note: String?
            if !resolved { note = reply.status.map { "HTTP \($0)" } ?? (reply.error ?? "Did not resolve.") }
            else if checked, found < attached.count { note = "Quote not found on the page." }
            else if !attached.isEmpty, !checked { note = "Quote not checked: page text not stored." }
            results.append(BenchCitation(url: url, status: reply.status, resolved: resolved, quotes: attached.count, quotesFound: found,
                                         valid: resolved, note: note, quotesChecked: checked))
        }
        return results
    }

    /// The document-derived fields (words, flaws, constraints, citations) recomputed on `base`; call and cost fields are kept.
    /// `fetcher` nil means citation checking is off.
    public static func applyDocument(to base: BenchMeasures, task: BenchTask, document: String, fetcher: (any BenchFetching)?) async -> BenchMeasures {
        var m = base
        let found = foundFlaws(task.plantedFlaws, in: document)
        let checks = checkConstraints(task.constraints, in: document)
        var citations: [BenchCitation] = []
        if let fetcher { citations = await Self.citations(document: document, fetcher: fetcher) }
        let cited = fetcher != nil ? citations.count : urls(in: document).count
        let resolved = citations.filter(\.resolved).count
        let checkedQuotes = citations.filter { $0.quotesChecked == true }
        let quoted = checkedQuotes.map(\.quotes).reduce(0, +), quotesFound = checkedQuotes.map(\.quotesFound).reduce(0, +)
        m.words = wordCount(document)
        m.flawsTotal = task.plantedFlaws.count; m.flawsFound = found
        m.flawRecall = task.plantedFlaws.isEmpty ? nil : Double(found.count) / Double(task.plantedFlaws.count)
        m.cited = cited; m.citationsValid = resolved
        m.citationShare = fetcher != nil && cited > 0 ? Double(resolved) / Double(cited) : nil
        m.resolveShare = m.citationShare
        m.citationsChecked = fetcher != nil; m.citations = citations
        m.quoted = quoted; m.quotesFound = quotesFound
        m.quoteShare = quoted > 0 ? Double(quotesFound) / Double(quoted) : nil
        m.constraints = checks; m.constraintsPassed = checks.filter(\.passed).count
        return m
    }

    /// All measures for one finished arm. `fetcher` nil means citation checking is off.
    public static func compute(task: BenchTask, document: String, calls: [BenchCall], seconds: Double,
                               fetcher: (any BenchFetching)?) async -> BenchMeasures {
        let own = calls.filter { !$0.reused }, reused = calls.filter(\.reused)
        var byProvider: [String: Int] = [:]
        for call in own { byProvider[call.provider.rawValue, default: 0] += 1 }
        func usd(_ list: [BenchCall]) -> Double { list.filter { $0.provider == .openrouter }.compactMap(\.costUSD).reduce(0, +) }
        let base = BenchMeasures(
            words: 0, flawsTotal: 0, flawsFound: [], flawRecall: nil, falseAlarms: nil, cited: 0, citationsValid: 0, citationShare: nil,
            citationsChecked: false, citations: [], constraints: [], constraintsPassed: 0, calls: own.count, reusedCalls: reused.count,
            callsByProvider: byProvider, claudeMessages: byProvider["claude"] ?? 0, codexMessages: byProvider["codex"] ?? 0,
            tokens: own.compactMap(\.tokens).reduce(0, +), usageUnknown: own.contains { $0.tokens == nil },
            openRouterUSD: usd(own), seconds: seconds,
            standaloneCalls: calls.count, standaloneTokens: calls.compactMap(\.tokens).reduce(0, +),
            standaloneOpenRouterUSD: usd(calls), standaloneSeconds: seconds + reused.map(\.seconds).reduce(0, +))
        return await applyDocument(to: base, task: task, document: document, fetcher: fetcher)
    }
}
