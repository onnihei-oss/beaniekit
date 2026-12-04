import Foundation

// Value types the table controller and its sheets share: the environment, model choices, display names and the
// code-context recipient list. Moved out of TableController.swift unchanged.

/// How the table gets its registry, local models, executables and provider client.
public struct TableEnvironment: Sendable {
    public var isFixture: Bool
    public var registry: @Sendable () throws -> ModelRegistry
    public var localReadiness: @Sendable () async -> LocalReadiness
    public var executables: @Sendable () -> (claude: String, codex: String)
    /// Called once, when a run is approved. Never at launch, never for a suggestion.
    public var client: @Sendable (_ root: URL, _ registry: ModelRegistry?) -> any TableCalling
    public var seed: UInt64
    /// Convene-time check of the OpenRouter key (the owner is present, so the Keychain may ask). A message means
    /// the key is not available and no plan is made; nil means it can be read. Never called for a table without an OpenRouter seat.
    public var keyProblem: @Sendable () async -> String? = { nil }
    /// Probes the Claude CLIs for a subscription sign-in. Given the workspace root when one is open.
    public var claudeDiscovery: @Sendable (_ root: URL?) async -> ClaudeDiscovery = { _ in ClaudeDiscovery(chosen: nil, candidates: []) }
    /// Reads the Codex CLI's version (`codex --version`); nil when unknown. The fixture reads nothing.
    public var codexVersion: @Sendable (_ path: String) async -> String? = { _ in nil }
    public var memoryFit: @Sendable () -> LocalMemoryFit = { LocalMemoryFit.current() }
    /// Seconds to wait before each retry while Ollama does not answer.
    public var localBackoff: [Double] = LocalStatus.backoff
    /// The cached euro rate (fast, no network) and a refresh that may fetch from the ECB. Display only.
    public var cachedEuroRate: @Sendable (ModelRegistry) async -> EuroRate? = { await $0.cachedEuroRate() }
    public var refreshEuroRate: @Sendable (ModelRegistry) async -> EuroRate? = { await $0.refreshEuroRate(using: ECBRateFetcher()) }
    /// Subscription usage limits seen in earlier runs. The fixture gets its own in-memory store.
    public var quota: TableQuotaStore = .shared

    public static func live() -> TableEnvironment {
        TableEnvironment(
            isFixture: false,
            registry: {
                try ModelRegistry(fileURL: FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Application Support/BeanieKit/roundtable-registry.sqlite"))
            },
            localReadiness: { await LocalAIAdapter().readiness() },
            executables: { LiveExecutables.discover() },
            client: { root, registry in
                let found = LiveExecutables.discover()
                return TableCallClient(root: root, claude: found.claude, codex: found.codex, registry: registry,
                                       onKeyStatus: { limit, usage in
                    guard let registry else { return }
                    Task { try? await registry.recordKeyStatus(limitRemainingUSD: limit, usageMonthlyUSD: usage) }
                })
            },
            seed: UInt64.random(in: 0...UInt64.max),
            keyProblem: { await OpenRouterKeyGuidance.check() },
            claudeDiscovery: { root in await ClaudeDiscovery.live(root: root) },
            codexVersion: { path in await CLIVersions.read(executable: path) })
    }

    public static func fixture(pause: Bool = false, delayNanos: UInt64 = 150_000_000) -> TableEnvironment {
        TableEnvironment(
            isFixture: true,
            registry: { try TableFixture.makeRegistry() },
            localReadiness: { TableFixture.localReadiness },
            executables: { ("/fixture/claude", "/fixture/codex") },
            client: { _, _ in TableFixture.client(pause: pause, delayNanos: delayNanos) },
            seed: 0,
            claudeDiscovery: { _ in ClaudeDiscovery.fixture() },
            memoryFit: { LocalMemoryFit(totalBytes: 128 * LocalMemoryFit.gib, workingSetBytes: 96 * LocalMemoryFit.gib,
                                        freeNowBytes: 96 * LocalMemoryFit.gib) },
            cachedEuroRate: { _ in TableFixture.euroRate },
            refreshEuroRate: { _ in TableFixture.euroRate },
            quota: .ephemeral())
    }

    public static func current(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> TableEnvironment {
        guard TableFixture.isEnabled(environment) else { return .live() }
        let delay = environment[TableFixture.delayKey].flatMap { UInt64($0) }.map { $0 * 1_000_000 } ?? 150_000_000
        return .fixture(pause: environment[TableFixture.pauseKey] == "1", delayNanos: delay)
    }
}

public enum TableBadge: String, Sendable { case lock, cloud, coin, flag }

/// One model the owner could seat, with why it is or is not available right now.
public struct TableModelChoice: Identifiable, Equatable, Sendable {
    public var provider: TableProvider
    public var model: String
    public var family: String
    public var strength: Int
    public var chinaHosted: Bool
    public var priceText: String
    public var digest: String?
    public var bytes: Int64?
    public var unavailableReason: String?
    /// Information that does not block seating, such as "key checked when you approve a run".
    public var note: String?
    public var id: String { provider.rawValue + ":" + model }
    public var isAvailable: Bool { unavailableReason == nil }
    public var displayName: String { TableNames.display(model) }
    public var badges: [TableBadge] {
        var list: [TableBadge] = [TableNames.badge(provider)]
        if chinaHosted { list.append(.flag) }
        return list
    }
    public func makeSeat(id: UUID = UUID(), lens: TableLens? = nil, perspective: String? = nil) -> TableSeat {
        TableSeat(id: id, provider: provider, model: model, digest: digest, bytes: bytes, family: family, strength: strength,
                  lens: lens, perspective: perspective)
    }
}

public enum TableNames {
    public static func badge(_ provider: TableProvider) -> TableBadge {
        switch provider { case .ollama: return .lock; case .claude, .codex: return .cloud; case .openrouter: return .coin }
    }
    public static func kind(_ provider: TableProvider) -> String {
        switch provider { case .ollama: return "local"; case .claude, .codex: return "subscription"; case .openrouter: return "OpenRouter" }
    }
    /// "claude-opus-5-5" becomes "Claude Opus 5.5"; "gpt-6.2-sol" becomes "GPT-6.2 Sol".
    public static func display(_ model: String) -> String {
        var name = model.split(separator: "/").last.map(String.init) ?? model
        name = name.replacingOccurrences(of: ":", with: " ")
        var tokens = name.split(separator: "-").map(String.init)
        if tokens.first?.lowercased() == "gpt" {
            tokens.removeFirst()
            let version = tokens.isEmpty ? "" : "-" + tokens.removeFirst()
            return "GPT" + version + (tokens.isEmpty ? "" : " " + tokens.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
        }
        var words: [String] = []
        for token in tokens {
            if token.allSatisfy(\.isNumber), let last = words.last, last.allSatisfy({ $0.isNumber || $0 == "." }), !last.isEmpty {
                words[words.count - 1] = last + "." + token
            } else { words.append(token.prefix(1).uppercased() + token.dropFirst()) }
        }
        return words.joined(separator: " ")
    }
}

extension TableNames {
    /// The pool rule the engine applies when the editor is not fixed. Nil for a fixed editor.
    public static func editorRule(_ setup: TableSetup) -> String? {
        guard !setup.fixedEditor, !setup.allowSameFamily, !setup.editorPool.isEmpty else { return nil }
        var seen = Set<String>(), names: [String] = []
        for seat in setup.editorPool where seen.insert(seat.model).inserted { names.append(display(seat.model)) }
        return "Editor: strongest seat from a family other than the leading draft \u{2014} " + names.joined(separator: " or ")
    }
}

/// One receiver of the code context, for the sheet's "who receives it" list.
public struct TableContextRecipient: Equatable, Sendable, Identifiable {
    public var provider: TableProvider
    public var model: String
    /// OpenRouter's zero-data-retention status from the registry; nil when unknown.
    public var zdr: Bool?
    public var chinaHosted: Bool
    public var id: String { provider.rawValue + ":" + model }
    /// "Anthropic (Claude subscription) · Claude Opus 5.5" and so on.
    public var text: String {
        let name = TableNames.display(model)
        switch provider {
        case .claude: return "Anthropic, Claude subscription · \(name)"
        case .codex: return "OpenAI, Codex subscription · \(name)"
        case .openrouter:
            let retention = zdr == true ? "zero data retention: yes" : (zdr == false ? "zero data retention: no" : "zero data retention: unknown")
            return "OpenRouter · \(name) · \(retention)" + (chinaHosted ? " · hosted in China" : "")
        case .ollama: return "This Mac (Ollama) · \(name) · nothing leaves this Mac"
        }
    }
}
