import Foundation

// Roundtable v2 tier presets with real model ids (PLAN_V3 "Tiers"; M2_DESIGN section 7).

public enum ProjectKind: String, Codable, CaseIterable, Sendable { case general, game, threeD, business, images, video, audio, web }

public enum TablePresets {
    /// Brainstorm seats each get a different sampled perspective.
    public static let perspectives = [
        "a speedrunner", "a parent with ten minutes a day", "a sound designer", "a first-time player",
        "a skeptical accountant", "a teacher planning a lesson", "an accessibility specialist", "a tired commuter on a phone",
        "a mod author", "a competitive streamer", "a night-shift nurse", "a retired carpenter",
    ]

    public static func autoTier(mode: TableMode, privateProject: Bool, highStakes: Bool) -> TableTier {
        if privateProject { return .private }
        if highStakes { return .deep }
        if mode == .brainstorm { return .fast }
        return .balanced
    }

    public static func setup(tier: TableTier, mode: TableMode, project: ProjectKind, registry: [RegistryModel],
                             local: [LocalModel], highStakes: Bool = false, seed: UInt64 = 0,
                             fit: LocalMemoryFit? = nil) throws -> TableSetup {
        func seat(_ id: String, effort: Effort? = nil) throws -> TableSeat {
            guard let m = registry.first(where: { $0.id == id }), m.status != "retired", !id.lowercased().contains(":free") else {
                throw SessionStoreError.invalid("The model \(id) is not available in the registry.")
            }
            return TableSeat(provider: m.provider, model: m.id, family: m.family, strength: m.strength, effort: effort)
        }
        func localSeat(_ name: String) throws -> TableSeat {
            guard let m = local.first(where: { $0.name == name && $0.localWeights }) else {
                throw SessionStoreError.invalid("The Private tier needs \(name) installed with local weights. Install it with Ollama first.")
            }
            return TableSeat(provider: .ollama, model: m.name, digest: m.digest, bytes: m.bytes)
        }
        func sampled(_ seats: [TableSeat]) -> [TableSeat] {
            guard mode == .brainstorm else { return seats }
            var state = seed &+ 0x9E37_79B9_7F4A_7C15
            var pool = perspectives
            return seats.map { s in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let index = Int((state >> 33) % UInt64(pool.count))
                var copy = s; copy.perspective = pool.remove(at: index); return copy
            }
        }
        let third = [ProjectKind.images, .video].contains(project) ? "qwen/qwen4-max" : "moonshotai/kimi-k3.1-pro"

        switch tier {
        case .fast:
            return TableSetup(mode: mode, tier: .fast,
                              drafters: sampled([try seat("gpt-6.2-sol", effort: .low), try seat("deepseek/deepseek-v4.1-flash-1017")]),
                              editorPool: [try seat("claude-sonnet-5-5")], fixedEditor: true, challengeRounds: 0, highStakes: highStakes,
                              limits: TableLimits(maxCalls: 12, perCallSeconds: 120, totalSeconds: 900, tokenStop: 150_000, maxCostUSD: 0.05))
        case .balanced:
            let drafters = [try seat("claude-opus-5-5"), try seat("gpt-6.2-sol"), try seat(third)]
            let editors = drafters.sorted { $0.strength > $1.strength }.map { s in
                TableSeat(provider: s.provider, model: s.model, family: s.family, strength: s.strength)
            }
            return TableSetup(mode: mode, tier: .balanced, drafters: sampled(drafters), editorPool: editors,
                              auditorPool: [try seat("google/gemini-4-hydrogen")], challengeRounds: 1, highStakes: highStakes,
                              limits: TableLimits(maxCalls: 28, perCallSeconds: 180, totalSeconds: 2400, tokenStop: 400_000, maxCostUSD: 0.40))
        case .deep:
            return TableSetup(mode: mode, tier: .deep,
                              drafters: sampled([try seat("claude-opus-5-5", effort: .high), try seat("gpt-6.2-astra"),
                                                 try seat("google/gemini-4-carbon"), try seat("moonshotai/kimi-k3.1-pro")]),
                              editorPool: [try seat("claude-fable-5-2"), try seat("gpt-6.2-astra")],
                              auditorPool: [try seat("google/gemini-4-carbon"), try seat("gpt-6.2-astra"), try seat("claude-opus-5-5")],
                              challengeRounds: 2, highStakes: highStakes,
                              limits: TableLimits(maxCalls: 44, perCallSeconds: 240, totalSeconds: 3600, tokenStop: 1_000_000, maxCostUSD: 1.50))
        case .private:
            // The editor is the same seat as the first drafter, so it must be the identical
            // (possibly perspective-sampled) definition: one seat id, one definition.
            var sameFamily = false
            var drafters: [TableSeat]
            if let fit {
                let picked = try privateDrafters(local: local, fit: fit)
                sameFamily = picked.sameFamily
                drafters = sampled(picked.seats)
                // One model in two chairs: each chair still needs its own perspective, even outside Brainstorm.
                if picked.oneModel { for index in drafters.indices where drafters[index].perspective == nil { drafters[index].perspective = perspectives[index] } }
            } else {
                drafters = sampled([try localSeat("qwen3.5:35b"), try localSeat("gemma4:26b")])
            }
            return TableSetup(mode: mode, tier: .private, drafters: drafters,
                              editorPool: [drafters[0]], fixedEditor: true, challengeRounds: 0, highStakes: highStakes,
                              allowSameFamily: sameFamily,
                              // Measured 23 Nov on a 32 GB Mac: slowest turn 48 s (cold 35b load + draft), run 185 s for 6 calls.
                              // Worst case per call: ~15 s load + 3,000 tokens at ~50 tokens/s + prefill, about 95 s.
                              limits: TableLimits(maxCalls: 12, perCallSeconds: 180, totalSeconds: 1800, tokenStop: 400_000, maxCostUSD: nil))
        }
    }

    /// Order the Private preset prefers; any other installed local model follows.
    static let privatePreference = ["qwen3.5:35b", "gemma4:26b", "qwen3.5:9b"]

    /// The Private tier's drafters on this Mac: installed local models that fit, two of different families when possible.
    /// One model that fits becomes two drafters (`oneModel`), which the caller gives different perspectives.
    static func privateDrafters(local: [LocalModel], fit: LocalMemoryFit) throws -> (seats: [TableSeat], sameFamily: Bool, oneModel: Bool) {
        let installed = local.filter(\.localWeights)
        var ordered: [LocalModel] = privatePreference.compactMap { name in installed.first { $0.name == name } }
        ordered += installed.filter { !privatePreference.contains($0.name) }
        let fitting = ordered.filter { if case .tooLarge = fit.verdict(weights: $0.bytes) { return false }; return true }
        func seat(_ m: LocalModel) -> TableSeat { TableSeat(provider: .ollama, model: m.name, digest: m.digest, bytes: m.bytes) }
        func family(_ m: LocalModel) -> String { TableSeat.defaultFamily(provider: .ollama, model: m.name) }
        guard let first = fitting.first else {
            guard let smallest = installed.map(\.bytes).min() else {
                throw SessionStoreError.invalid("The Private tier needs a local model. Install one with Ollama first (for example ollama pull qwen3.5:9b).")
            }
            let need = LocalMemoryFit.gigabytes(LocalMemoryFit.needBytes(weights: smallest, context: 8_192))
            throw SessionStoreError.invalid("The Private tier needs a local model that fits in memory. The smallest one installed needs about \(need), and this Mac can give a model at most \(LocalMemoryFit.gigabytes(fit.modelLimitBytes)).")
        }
        if let other = fitting.dropFirst().first(where: { family($0) != family(first) }) { return ([seat(first), seat(other)], false, false) }
        if fitting.count >= 2 { return ([seat(first), seat(fitting[1])], true, false) }
        return ([seat(first), seat(first)], true, true)
    }
}
