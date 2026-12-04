import Foundation

/// Remembers when a subscription (Claude, ChatGPT/Codex) hit its usage limit, so the seat picker can grey those
/// models before the next Convene. Kept in the app's preferences: one small JSON entry per provider, no account data.
public final class TableQuotaStore: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// When the provider said the limit resets, if it said.
        public var until: Date?
        /// When the limit was seen.
        public var at: Date
    }
    /// Without a reset time, a limit counts for this long after it was seen.
    public static let unknownWindow: TimeInterval = 3600

    public static let shared = TableQuotaStore(defaults: .standard)
    private let defaults: UserDefaults
    private let lock = NSLock()
    public init(defaults: UserDefaults) { self.defaults = defaults }

    /// A store that lives only in memory, for fixtures and tests.
    public static func ephemeral() -> TableQuotaStore {
        let name = "beaniekit.quota.ephemeral." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return TableQuotaStore(defaults: defaults)
    }

    private func key(_ provider: TableProvider) -> String { "roundtable.quota." + provider.rawValue }

    public func record(_ provider: TableProvider, resetsAt: Date?, at: Date) {
        guard provider == .claude || provider == .codex, let data = try? JSONEncoder().encode(Entry(until: resetsAt, at: at)) else { return }
        lock.lock(); defer { lock.unlock() }
        defaults.set(data, forKey: key(provider))
    }

    public func clear(_ provider: TableProvider) {
        lock.lock(); defer { lock.unlock() }
        defaults.removeObject(forKey: key(provider))
    }

    /// The limit still in force at `now`, or nil. Expired entries are removed.
    public func limit(_ provider: TableProvider, now: Date = Date()) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        guard let data = defaults.data(forKey: key(provider)), let entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        let end = entry.until ?? entry.at.addingTimeInterval(Self.unknownWindow)
        guard end > now else { defaults.removeObject(forKey: key(provider)); return nil }
        return entry
    }

    /// "ChatGPT's usage limit is reached until 24 Nov, 17:05." or nil when the subscription is usable.
    public func reason(_ provider: TableProvider, now: Date = Date()) -> String? {
        guard let entry = limit(provider, now: now) else { return nil }
        let name = provider == .codex ? "ChatGPT" : "Claude"
        if let until = entry.until { return "\(name)'s usage limit is reached until \(TableFailureText.dateText(until))." }
        return "\(name)'s usage limit was reached at \(TableFailureText.dateText(entry.at)). Try again later or pick another model."
    }
}
