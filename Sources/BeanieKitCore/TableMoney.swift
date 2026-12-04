import Foundation

// Display-only money. OpenRouter bills in US dollars, so every cap, ledger, budget file and preflight sum stays in USD.
// Only the text shown to the owner changes: euros first, dollars in brackets.

public struct EuroRate: Codable, Equatable, Sendable {
    public var eurPerUSD: Double
    /// The ECB reference date, YYYY-MM-DD.
    public var date: String
    public init(eurPerUSD: Double, date: String) { self.eurPerUSD = eurPerUSD; self.date = date }

    public static let allowedRange = 0.5...1.5

    var isValid: Bool { eurPerUSD.isFinite && Self.allowedRange.contains(eurPerUSD) && Self.parseDate(date) != nil }

    static func parseDate(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        guard text.count == 10 else { return nil }
        return f.date(from: text)
    }

    /// Days since the rate date, or nil when the date is not valid.
    func ageDays(now: Date) -> Double? { Self.parseDate(date).map { now.timeIntervalSince($0) / 86_400 } }

    /// The ECB daily reference XML: `<Cube time='2026-11-20'><Cube currency='USD' rate='1.0870'/>`. The USD entry is
    /// US dollars per euro, so `eurPerUSD` is its inverse. Nil when the document or the rate is not acceptable.
    public static func parseECB(_ data: Data) -> EuroRate? {
        final class Delegate: NSObject, XMLParserDelegate {
            var date: String?
            var usd: Double?
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                        attributes: [String: String]) {
                guard name == "Cube" else { return }
                if let time = attributes["time"] { date = time }
                if attributes["currency"] == "USD", let rate = attributes["rate"].flatMap(Double.init) { usd = rate }
            }
        }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let delegate = Delegate()
        parser.delegate = delegate
        guard parser.parse(), let date = delegate.date, let usd = delegate.usd, usd.isFinite, usd > 0 else { return nil }
        let rate = EuroRate(eurPerUSD: 1 / usd, date: date)
        return rate.isValid ? rate : nil
    }
}

public enum TableMoney {
    /// "€0.0041 ($0.0045)"; USD only when no rate is known. Under one cent shows 4 decimals, otherwise 2.
    public static func text(usd: Double, rate: EuroRate?) -> String {
        guard usd.isFinite, usd > 0 else { return rate == nil ? "$0.00" : "€0.00" }
        let dollars = amount(usd, symbol: "$")
        guard let rate, rate.isValid else { return dollars }
        return amount(usd * rate.eurPerUSD, symbol: "€") + " (" + dollars + ")"
    }

    /// Per-million-token prices, e.g. "€1.84 in, €9.20 out per million tokens ($2.00, $10.00)".
    public static func perMillion(promptUSD: Double, completionUSD: Double, rate: EuroRate?) -> String {
        let p = String(format: "%.2f", promptUSD), c = String(format: "%.2f", completionUSD)
        guard let rate, rate.isValid else { return "$\(p) in, $\(c) out per million tokens" }
        return "€" + String(format: "%.2f", promptUSD * rate.eurPerUSD) + " in, €" + String(format: "%.2f", completionUSD * rate.eurPerUSD)
            + " out per million tokens ($\(p), $\(c))"
    }

    public static func rateNote(_ rate: EuroRate?) -> String? {
        rate.map { "Euro amounts use the ECB rate of \($0.date)." }
    }

    private static func amount(_ value: Double, symbol: String) -> String {
        symbol + String(format: value < 0.01 ? "%.4f" : "%.2f", value)
    }
}

public protocol EuroRateFetching: Sendable {
    func fetchECBDaily() async throws -> Data
}

/// Real fetch: ephemeral session, no cookies, 20 s timeout, 1 MB cap, https to www.ecb.europa.eu only.
public struct ECBRateFetcher: EuroRateFetching {
    public static let maxBytes = 1024 * 1024
    public static let host = "www.ecb.europa.eu"
    public init() {}

    static func checkedURL() throws -> URL {
        guard let url = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"),
              url.scheme == "https", url.host == host else {
            throw SessionStoreError.invalid("The euro rate only comes from https://www.ecb.europa.eu.")
        }
        return url
    }

    public func fetchECBDaily() async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20; config.timeoutIntervalForResource = 20
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: try Self.checkedURL(), timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.host == Self.host,
              data.count <= Self.maxBytes else {
            throw SessionStoreError.invalid("The euro rate could not be refreshed.")
        }
        return data
    }
}

extension ModelRegistry {
    public static let euroRateMaxAgeDays = 7.0

    /// Cached rate from the `meta` table, or nil if missing or not acceptable.
    public func cachedEuroRate() -> EuroRate? {
        guard let json = (try? metaValue("euroRate")) ?? nil, let data = json.data(using: .utf8),
              let rate = try? JSONDecoder().decode(EuroRate.self, from: data), rate.isValid else { return nil }
        return rate
    }

    /// Keeps the cached rate while it is at most 7 days old; otherwise fetches. Any failure keeps the last cached rate.
    @discardableResult
    public func refreshEuroRate(using fetcher: EuroRateFetching, now: Date = Date()) async -> EuroRate? {
        let cached = cachedEuroRate()
        if let cached, let age = cached.ageDays(now: now), age <= Self.euroRateMaxAgeDays { return cached }
        guard let data = try? await fetcher.fetchECBDaily(), let fresh = EuroRate.parseECB(data),
              let json = try? JSONEncoder().encode(fresh), let text = String(data: json, encoding: .utf8) else { return cached }
        do { try storeMeta("euroRate", text) } catch { return fresh }
        return fresh
    }
}
