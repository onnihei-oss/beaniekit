import Foundation
import CSQLite
import Darwin

// Roundtable v2 model registry and usage ledger (docs/roundtable/M2_DESIGN.md sections 3 and 4).
// App-level SQLite file; seeded from the PLAN_V3 roster. A refresh never seats a model.

public struct RegistryModel: Equatable, Identifiable, Sendable {
    public var id: String
    public var provider: TableProvider
    public var family: String
    public var region: String
    /// "noTraining", "local", "subscription", or "unverified" (a candidate not on the ZDR list).
    public var privacyClass: String
    public var strength: Int
    public var promptUSDPerMTok: Double
    public var completionUSDPerMTok: Double
    public var contextTokens: Int
    public var zdr: Bool
    public var chinaHosted: Bool
    /// "seated", "candidate" or "retired".
    public var status: String
    public var flags: [String]
    public init(id: String, provider: TableProvider, family: String? = nil, region: String = "US",
                privacyClass: String, strength: Int? = nil, promptUSDPerMTok: Double = 0, completionUSDPerMTok: Double = 0,
                contextTokens: Int = 0, zdr: Bool = false, chinaHosted: Bool = false, status: String = "seated", flags: [String] = []) {
        self.id = id; self.provider = provider
        self.family = family ?? TableSeat.defaultFamily(provider: provider, model: id)
        self.region = region; self.privacyClass = privacyClass
        self.strength = strength ?? TableSeat.defaultStrength(model: id)
        self.promptUSDPerMTok = promptUSDPerMTok; self.completionUSDPerMTok = completionUSDPerMTok
        self.contextTokens = contextTokens; self.zdr = zdr; self.chinaHosted = chinaHosted
        self.status = status; self.flags = flags
    }
}

public struct ListedModel: Equatable, Sendable {
    public var id: String
    public var promptUSDPerMTok: Double?
    public var completionUSDPerMTok: Double?
    public var contextTokens: Int?
    public init(id: String, promptUSDPerMTok: Double?, completionUSDPerMTok: Double?, contextTokens: Int?) {
        self.id = id; self.promptUSDPerMTok = promptUSDPerMTok; self.completionUSDPerMTok = completionUSDPerMTok
        self.contextTokens = contextTokens
    }
}

public struct RefreshReport: Equatable, Sendable {
    public var updated: [String] = []
    /// Seated models whose price rose by more than 50 percent.
    public var priceJumps: [String] = []
    /// Seated models whose listed zero-data-retention status turned false; the registry kept it true and flagged it.
    public var zdrChanged: [String] = []
    public var newCandidates: [String] = []
    public init() {}
}

public protocol RegistryFetching: Sendable {
    func fetchModels() async throws -> Data
    func fetchZDR() async throws -> Data
}

/// Real fetch: ephemeral session, no cookies, 20 s timeout, 8 MB cap, https to openrouter.ai only.
public struct OpenRouterRegistryFetcher: RegistryFetching {
    public static let maxBytes = 8 * 1024 * 1024
    public init() {}
    public func fetchModels() async throws -> Data { try await get("/api/v1/models") }
    public func fetchZDR() async throws -> Data { try await get("/api/v1/endpoints/zdr") }

    static func checkedURL(_ path: String) throws -> URL {
        guard let url = URL(string: "https://openrouter.ai" + path), url.scheme == "https", url.host == "openrouter.ai" else {
            throw SessionStoreError.invalid("Registry refresh only talks to https://openrouter.ai.")
        }
        return url
    }
    private func get(_ path: String) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20; config.timeoutIntervalForResource = 20
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: try Self.checkedURL(path), timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.host == "openrouter.ai",
              data.count <= Self.maxBytes else {
            throw SessionStoreError.invalid("The model list could not be refreshed.")
        }
        return data
    }
}

public actor ModelRegistry {
    public static let refreshInterval: TimeInterval = 7 * 86_400
    private let db: OpaquePointer

    public init(fileURL: URL) throws {
        let fm = FileManager.default
        let folder = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for suffix in ["", "-journal", "-wal", "-shm"] {
            var info = stat()
            if lstat(fileURL.path + suffix, &info) == 0 {
                guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else {
                    throw SessionStoreError.invalid("Registry storage cannot use linked or redirected files.")
                }
            } else if errno != ENOENT { throw SessionStoreError.invalid("Could not verify registry storage.") }
        }
        guard let resolved = realpath(folder.path, nil) else { throw SessionStoreError.invalid("Could not resolve the registry directory.") }
        let openPath = String(cString: resolved) + "/" + fileURL.lastPathComponent
        free(resolved)
        let existed = fm.fileExists(atPath: fileURL.path)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(openPath, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let opened = handle else {
            if let handle { sqlite3_close(handle) }
            throw SessionStoreError.invalid("Could not open the model registry.")
        }
        do {
            sqlite3_busy_timeout(opened, 2000)
            if !existed { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path) }
            try Self.migrate(opened)
        } catch { sqlite3_close(opened); throw error }
        db = opened
    }

    deinit { sqlite3_close(db) }

    // MARK: Schema and seed

    private static func migrate(_ db: OpaquePointer) throws {
        let version = try scalar(db, "PRAGMA user_version")
        guard version <= 1 else { throw SessionStoreError.invalid("The model registry needs a newer BeanieKit version.") }
        try exec(db, "BEGIN IMMEDIATE")
        do {
            if try scalar(db, "PRAGMA user_version") == 0 {
                guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'") == 0 else {
                    throw SessionStoreError.invalid("Unrecognized registry database. Existing data was kept.")
                }
                try exec(db, """
                CREATE TABLE models (id TEXT PRIMARY KEY NOT NULL, provider TEXT NOT NULL, family TEXT NOT NULL, region TEXT NOT NULL,
                  privacy_class TEXT NOT NULL, strength INTEGER NOT NULL, prompt_usd_per_mtok REAL NOT NULL,
                  completion_usd_per_mtok REAL NOT NULL, context_tokens INTEGER NOT NULL, zdr INTEGER NOT NULL,
                  china_hosted INTEGER NOT NULL, status TEXT NOT NULL, updated_at REAL NOT NULL,
                  previous_prompt_usd REAL, previous_completion_usd REAL, flags TEXT NOT NULL DEFAULT '')
                """)
                try exec(db, "CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
                try exec(db, """
                CREATE TABLE usage (run_id TEXT NOT NULL, call_index INTEGER NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL,
                  input_tokens INTEGER NOT NULL, output_tokens INTEGER NOT NULL, cost_usd REAL NOT NULL, at REAL NOT NULL,
                  PRIMARY KEY (run_id, call_index))
                """)
                for model in seedModels { try insert(db, model, at: 0) }
                try exec(db, "PRAGMA user_version = 1")
            }
            // A registry made before the windows were recorded holds 0 for the subscription models. Filling them in is
            // idempotent and leaves user_version alone, so an older build can still open the file.
            try exec(db, "UPDATE models SET context_tokens = \(subscriptionContextTokens) WHERE provider IN ('claude','codex') AND privacy_class = 'subscription' AND context_tokens = 0")
            try exec(db, "COMMIT")
        } catch { try? exec(db, "ROLLBACK"); throw error }
    }

    /// The context window recorded for Claude and Codex subscription models (both families have at least 200k tokens).
    public static let subscriptionContextTokens = 200_000

    /// PLAN_V3 roster. Idempotent because it only runs on a brand-new database (and inserts use OR IGNORE).
    public static let seedModels: [RegistryModel] = {
        func sub(_ id: String, _ provider: TableProvider) -> RegistryModel {
            RegistryModel(id: id, provider: provider, privacyClass: "subscription", contextTokens: subscriptionContextTokens)
        }
        func router(_ id: String, _ p: Double, _ c: Double, china: Bool = false) -> RegistryModel {
            RegistryModel(id: id, provider: .openrouter, region: china ? "CN" : "US", privacyClass: "noTraining",
                          promptUSDPerMTok: p, completionUSDPerMTok: c, contextTokens: 200_000, zdr: !china, chinaHosted: china)
        }
        func local(_ id: String) -> RegistryModel {
            RegistryModel(id: id, provider: .ollama, region: "local", privacyClass: "local")
        }
        return [
            sub("claude-fable-5-2", .claude), sub("claude-opus-5-5", .claude), sub("claude-sonnet-5-5", .claude),
            sub("claude-haiku-5-5", .claude),
            sub("gpt-6.2-astra", .codex), sub("gpt-6.2-sol", .codex), sub("gpt-6-luna", .codex),
            router("google/gemini-4-carbon", 2, 10), router("google/gemini-4-hydrogen", 1.5, 7.5),
            router("moonshotai/kimi-k3.1-pro", 2, 10, china: true), router("qwen/qwen4-max", 1.425, 4.275, china: true),
            router("deepseek/deepseek-v4.1-flash-1017", 0.15, 0.60), router("meta/muse-ember", 0.10, 0.50),
            local("qwen3.5:35b"), local("gemma4:26b"), local("qwen3.5:9b"),
        ]
    }()

    private static func insert(_ db: OpaquePointer, _ m: RegistryModel, at: Double) throws {
        let stmt = try prepare(db, "INSERT OR IGNORE INTO models (id, provider, family, region, privacy_class, strength, prompt_usd_per_mtok, completion_usd_per_mtok, context_tokens, zdr, china_hosted, status, updated_at, flags) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, m.id, -1, t); sqlite3_bind_text(stmt, 2, m.provider.rawValue, -1, t)
        sqlite3_bind_text(stmt, 3, m.family, -1, t); sqlite3_bind_text(stmt, 4, m.region, -1, t)
        sqlite3_bind_text(stmt, 5, m.privacyClass, -1, t); sqlite3_bind_int64(stmt, 6, Int64(m.strength))
        sqlite3_bind_double(stmt, 7, m.promptUSDPerMTok); sqlite3_bind_double(stmt, 8, m.completionUSDPerMTok)
        sqlite3_bind_int64(stmt, 9, Int64(m.contextTokens)); sqlite3_bind_int(stmt, 10, m.zdr ? 1 : 0)
        sqlite3_bind_int(stmt, 11, m.chinaHosted ? 1 : 0); sqlite3_bind_text(stmt, 12, m.status, -1, t)
        sqlite3_bind_double(stmt, 13, at); sqlite3_bind_text(stmt, 14, m.flags.joined(separator: ","), -1, t)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
    }

    // MARK: Reads

    public func snapshot() throws -> [RegistryModel] {
        let stmt = try Self.prepare(db, "SELECT id, provider, family, region, privacy_class, strength, prompt_usd_per_mtok, completion_usd_per_mtok, context_tokens, zdr, china_hosted, status, flags FROM models ORDER BY id")
        defer { sqlite3_finalize(stmt) }
        var out: [RegistryModel] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw Self.failure(db) }
            func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
            guard let provider = TableProvider(rawValue: text(1)) else { continue }
            out.append(RegistryModel(id: text(0), provider: provider, family: text(2), region: text(3), privacyClass: text(4),
                                     strength: Int(sqlite3_column_int64(stmt, 5)), promptUSDPerMTok: sqlite3_column_double(stmt, 6),
                                     completionUSDPerMTok: sqlite3_column_double(stmt, 7), contextTokens: Int(sqlite3_column_int64(stmt, 8)),
                                     zdr: sqlite3_column_int(stmt, 9) != 0, chinaHosted: sqlite3_column_int(stmt, 10) != 0,
                                     status: text(11), flags: text(12).split(separator: ",").map(String.init)))
        }
        return out
    }

    public func model(_ id: String) throws -> RegistryModel? { try snapshot().first { $0.id == id } }

    /// Seated or candidate, never `:free`; OpenRouter models also need a no-training privacy class.
    public func allowlisted(_ id: String) -> Bool {
        guard !id.lowercased().contains(":free"), let m = try? model(id), m.status == "seated" || m.status == "candidate" else { return false }
        return m.provider != .openrouter || m.privacyClass == "noTraining"
    }

    public func lastRefresh() throws -> Date? {
        let stmt = try Self.prepare(db, "SELECT value FROM meta WHERE key = 'last_refresh'")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let v = sqlite3_column_text(stmt, 0), let t = Double(String(cString: v)) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    public func needsRefresh(now: Date = Date()) -> Bool {
        guard let last = try? lastRefresh() else { return true }
        return now.timeIntervalSince(last) > Self.refreshInterval
    }

    // MARK: Refresh

    public static func parseOpenRouterModels(_ data: Data) throws -> [ListedModel] {
        guard data.count <= 8 * 1024 * 1024, let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            throw SessionStoreError.invalid("Unrecognized model list.")
        }
        func perMTok(_ value: Any?) -> Double? {
            let number: Double?
            if let s = value as? String { number = Double(s) } else if let n = value as? NSNumber { number = n.doubleValue } else { number = nil }
            guard let number, number.isFinite, number >= 0 else { return nil }   // "-1" marks variable pricing
            return number * 1_000_000
        }
        return list.compactMap { entry in
            guard let id = entry["id"] as? String, !id.isEmpty, id.utf8.count <= 128 else { return nil }
            let pricing = entry["pricing"] as? [String: Any]
            let context = (entry["context_length"] as? NSNumber).map { $0.intValue }
            return ListedModel(id: id, promptUSDPerMTok: perMTok(pricing?["prompt"]), completionUSDPerMTok: perMTok(pricing?["completion"]),
                               contextTokens: context.flatMap { $0 > 0 ? $0 : nil })
        }
    }

    public static func parseZDREndpoints(_ data: Data) throws -> Set<String> {
        guard data.count <= 8 * 1024 * 1024, let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            throw SessionStoreError.invalid("Unrecognized zero-data-retention list.")
        }
        return Set(list.compactMap { ($0["model_id"] as? String) ?? ($0["model"] as? String) })
    }

    private static let chinaVendors: Set<String> = ["moonshotai", "qwen", "z-ai", "minimax", "baidu", "tencent", "bytedance"]

    /// Updates known OpenRouter models, flags price jumps, and adds unknown ids as candidates. Never seats anything.
    @discardableResult
    public func apply(listed: [ListedModel], zdr: Set<String>, now: Date = Date()) throws -> RefreshReport {
        var report = RefreshReport()
        let known = Dictionary(uniqueKeysWithValues: try snapshot().map { ($0.id, $0) })
        try Self.exec(db, "BEGIN IMMEDIATE")
        do {
            for item in listed {
                if let old = known[item.id] {
                    guard old.provider == .openrouter else { continue }
                    var new = old
                    let seated = old.status == "seated"
                    // A seated model's estimate price is a floor: a refresh may raise it, never lower it.
                    if let p = item.promptUSDPerMTok { new.promptUSDPerMTok = seated ? max(old.promptUSDPerMTok, p) : p }
                    if let c = item.completionUSDPerMTok { new.completionUSDPerMTok = seated ? max(old.completionUSDPerMTok, c) : c }
                    if let ctx = item.contextTokens { new.contextTokens = ctx }
                    if !zdr.isEmpty {
                        let listed = zdr.contains(item.id)
                        if seated, old.zdr, !listed {
                            // Do not silently drop a seated model's privacy status; flag it for the owner.
                            report.zdrChanged.append(item.id)
                            if !new.flags.contains("zdrChanged") { new.flags.append("zdrChanged") }
                        } else { new.zdr = listed }
                    }
                    let priceChanged = new.promptUSDPerMTok != old.promptUSDPerMTok || new.completionUSDPerMTok != old.completionUSDPerMTok
                    if old.status == "seated", priceChanged,
                       new.promptUSDPerMTok > old.promptUSDPerMTok * 1.5 || new.completionUSDPerMTok > old.completionUSDPerMTok * 1.5 {
                        report.priceJumps.append(item.id)
                        if !new.flags.contains("priceJump") { new.flags.append("priceJump") }
                    }
                    if old.status == "seated", priceChanged, !new.flags.contains("priceJump"), !new.flags.contains("priceRaised") {
                        new.flags.append("priceRaised")
                    }
                    guard new != old else { continue }
                    let stmt = try Self.prepare(db, """
                    UPDATE models SET prompt_usd_per_mtok=?, completion_usd_per_mtok=?, context_tokens=?, zdr=?, flags=?, updated_at=?,
                      previous_prompt_usd = CASE WHEN ? THEN ? ELSE previous_prompt_usd END,
                      previous_completion_usd = CASE WHEN ? THEN ? ELSE previous_completion_usd END WHERE id=?
                    """)
                    defer { sqlite3_finalize(stmt) }
                    let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    sqlite3_bind_double(stmt, 1, new.promptUSDPerMTok); sqlite3_bind_double(stmt, 2, new.completionUSDPerMTok)
                    sqlite3_bind_int64(stmt, 3, Int64(new.contextTokens)); sqlite3_bind_int(stmt, 4, new.zdr ? 1 : 0)
                    sqlite3_bind_text(stmt, 5, new.flags.joined(separator: ","), -1, t); sqlite3_bind_double(stmt, 6, now.timeIntervalSince1970)
                    sqlite3_bind_int(stmt, 7, priceChanged ? 1 : 0); sqlite3_bind_double(stmt, 8, old.promptUSDPerMTok)
                    sqlite3_bind_int(stmt, 9, priceChanged ? 1 : 0); sqlite3_bind_double(stmt, 10, old.completionUSDPerMTok)
                    sqlite3_bind_text(stmt, 11, item.id, -1, t)
                    guard sqlite3_step(stmt) == SQLITE_DONE else { throw Self.failure(db) }
                    report.updated.append(item.id)
                } else {
                    let lower = item.id.lowercased()
                    let parts = item.id.split(separator: "/", omittingEmptySubsequences: false)
                    guard !lower.contains(":free"), !item.id.contains("~"), parts.count == 2,
                          let p = item.promptUSDPerMTok, let c = item.completionUSDPerMTok else { continue }
                    let china = Self.chinaVendors.contains(String(parts[0]).lowercased())
                    let listedZDR = zdr.contains(item.id)
                    // Without a ZDR listing a candidate stays "unverified" and off the allowlist.
                    let candidate = RegistryModel(id: item.id, provider: .openrouter, region: china ? "CN" : "US",
                                                  privacyClass: listedZDR ? "noTraining" : "unverified", promptUSDPerMTok: p,
                                                  completionUSDPerMTok: c, contextTokens: item.contextTokens ?? 0, zdr: listedZDR,
                                                  chinaHosted: china, status: "candidate")
                    try Self.insert(db, candidate, at: now.timeIntervalSince1970)
                    report.newCandidates.append(item.id)
                }
            }
            try Self.exec(db, "COMMIT")
        } catch { try? Self.exec(db, "ROLLBACK"); throw error }
        return report
    }

    public func refresh(using fetcher: RegistryFetching, now: Date = Date()) async throws -> RefreshReport {
        let listed = try Self.parseOpenRouterModels(try await fetcher.fetchModels())
        let zdr = try Self.parseZDREndpoints(try await fetcher.fetchZDR())
        let report = try apply(listed: listed, zdr: zdr, now: now)
        try setMeta("last_refresh", String(now.timeIntervalSince1970))
        return report
    }

    func storeMeta(_ key: String, _ value: String) throws { try setMeta(key, value) }

    func metaValue(_ key: String) throws -> String? {
        let stmt = try Self.prepare(db, "SELECT value FROM meta WHERE key = ?")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_ROW, let v = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: v)
    }

    private func setMeta(_ key: String, _ value: String) throws {
        let stmt = try Self.prepare(db, "INSERT OR REPLACE INTO meta (key, value) VALUES (?,?)")
        defer { sqlite3_finalize(stmt) }
        let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, key, -1, t); sqlite3_bind_text(stmt, 2, value, -1, t)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw Self.failure(db) }
    }

    // MARK: Key status (monthly guard)

    /// The OpenRouter key's remaining credit and this month's usage, as the last call reported them.
    public struct KeyStatusRecord: Equatable, Sendable {
        public var limitRemainingUSD: Double?
        public var usageMonthlyUSD: Double?
        public var at: Date
    }

    public func recordKeyStatus(limitRemainingUSD: Double?, usageMonthlyUSD: Double?, at: Date = Date()) throws {
        guard limitRemainingUSD != nil || usageMonthlyUSD != nil else { return }
        func valid(_ v: Double?) -> String? { v.flatMap { $0.isFinite && $0 >= 0 ? String($0) : nil } }
        try setMeta("key_limit_remaining", valid(limitRemainingUSD) ?? "")
        try setMeta("key_usage_monthly", valid(usageMonthlyUSD) ?? "")
        try setMeta("key_status_at", String(at.timeIntervalSince1970))
    }

    public func lastKeyStatus() throws -> KeyStatusRecord? {
        func meta(_ key: String) throws -> String? {
            let stmt = try Self.prepare(db, "SELECT value FROM meta WHERE key = ?")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            guard sqlite3_step(stmt) == SQLITE_ROW, let v = sqlite3_column_text(stmt, 0) else { return nil }
            return String(cString: v)
        }
        guard let at = try meta("key_status_at").flatMap(Double.init) else { return nil }
        return KeyStatusRecord(limitRemainingUSD: try meta("key_limit_remaining").flatMap(Double.init),
                               usageMonthlyUSD: try meta("key_usage_monthly").flatMap(Double.init),
                               at: Date(timeIntervalSince1970: at))
    }

    public func markRefreshed(at date: Date) throws { try setMeta("last_refresh", String(date.timeIntervalSince1970)) }

    // MARK: Usage ledger

    public func record(runID: UUID, callIndex: Int, provider: TableProvider, model: String, inputTokens: Int, outputTokens: Int,
                       costUSD: Double, at: Date = Date()) throws {
        guard costUSD.isFinite, costUSD >= 0, inputTokens >= 0, outputTokens >= 0, callIndex >= 0 else {
            throw SessionStoreError.invalid("Invalid usage record.")
        }
        let stmt = try Self.prepare(db, "INSERT OR IGNORE INTO usage (run_id, call_index, provider, model, input_tokens, output_tokens, cost_usd, at) VALUES (?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, runID.uuidString, -1, t); sqlite3_bind_int64(stmt, 2, Int64(callIndex))
        sqlite3_bind_text(stmt, 3, provider.rawValue, -1, t); sqlite3_bind_text(stmt, 4, model, -1, t)
        sqlite3_bind_int64(stmt, 5, Int64(inputTokens)); sqlite3_bind_int64(stmt, 6, Int64(outputTokens))
        sqlite3_bind_double(stmt, 7, costUSD); sqlite3_bind_double(stmt, 8, at.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw Self.failure(db) }
    }

    /// OpenRouter spend since the start of `now`'s calendar month (UTC, so the boundary is stable).
    public func monthToDateOpenRouterUSD(now: Date = Date()) throws -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let stmt = try Self.prepare(db, "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE provider = 'openrouter' AND at >= ? AND at <= ?")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, start.timeIntervalSince1970); sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw Self.failure(db) }
        return sqlite3_column_double(stmt, 0)
    }

    // MARK: SQLite helpers

    private static func failure(_ db: OpaquePointer) -> SessionStoreError {
        .invalid("Model registry storage: \(String(cString: sqlite3_errmsg(db))).")
    }
    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure(db) }
    }
    private static func prepare(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure(db) }
        return stmt
    }
    private static func scalar(_ db: OpaquePointer, _ sql: String) throws -> Int {
        let stmt = try prepare(db, sql); defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure(db) }
        return Int(sqlite3_column_int(stmt, 0))
    }
}
