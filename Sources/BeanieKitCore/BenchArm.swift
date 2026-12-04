import Foundation

// Roundtable benchmark: arms as configs (PLAN_V3 "Arms"). An arms file lists them; the runner turns each into
// either direct calls (solo, self-refine) or a `TableSetup` (everything else).

public struct BenchModelRef: Codable, Equatable, Sendable {
    public var provider: TableProvider
    public var model: String
    public var effort: Effort?
    public init(provider: TableProvider, model: String, effort: Effort? = nil) {
        self.provider = provider; self.model = model; self.effort = effort
    }
    /// A fresh seat each time, so one model can fill several seats.
    func seat(lens: TableLens? = nil, perspective: String? = nil) -> TableSeat {
        TableSeat(provider: provider, model: model, lens: lens, perspective: perspective, effort: effort)
    }
}

public enum BenchArmKind: String, Codable, CaseIterable, Sendable {
    case solo, selfRefine, bestOf3, threeLenses, duo, table, fuse, deep
}

public struct BenchArm: Codable, Equatable, Sendable {
    public var id: String
    public var kind: BenchArmKind
    /// solo, selfRefine, bestOf3, threeLenses.
    public var model: BenchModelRef?
    /// duo.
    public var a: BenchModelRef?
    public var b: BenchModelRef?
    public var editor: BenchModelRef?
    /// table: a preset tier, or explicit seat lists.
    public var preset: TableTier?
    public var drafters: [BenchModelRef]?
    public var editors: [BenchModelRef]?
    public var auditors: [BenchModelRef]?
    public var challengeRounds: Int?
    public var allowSameFamily: Bool?
    public var fixedEditor: Bool?
    public var combine: TableCombine?
    public var limits: TableLimits?
    /// fuse: the id of the arm whose run is forked.
    public var of: String?
    /// Free text for the reader of the arms file (not used by the runner).
    public var note: String?

    public init(id: String, kind: BenchArmKind, model: BenchModelRef? = nil, a: BenchModelRef? = nil, b: BenchModelRef? = nil,
                editor: BenchModelRef? = nil, preset: TableTier? = nil, drafters: [BenchModelRef]? = nil,
                editors: [BenchModelRef]? = nil, auditors: [BenchModelRef]? = nil, challengeRounds: Int? = nil,
                allowSameFamily: Bool? = nil, fixedEditor: Bool? = nil, combine: TableCombine? = nil,
                limits: TableLimits? = nil, of: String? = nil, note: String? = nil) {
        self.id = id; self.kind = kind; self.model = model; self.a = a; self.b = b; self.editor = editor; self.preset = preset
        self.drafters = drafters; self.editors = editors; self.auditors = auditors; self.challengeRounds = challengeRounds
        self.allowSameFamily = allowSameFamily; self.fixedEditor = fixedEditor; self.combine = combine
        self.limits = limits; self.of = of; self.note = note
    }

    public static func solo(_ id: String = "solo", _ model: BenchModelRef) -> BenchArm { BenchArm(id: id, kind: .solo, model: model) }
    public static func selfRefine(_ id: String = "self-refine", _ model: BenchModelRef) -> BenchArm { BenchArm(id: id, kind: .selfRefine, model: model) }
    public static func bestOf3(_ id: String = "best-of-3", _ model: BenchModelRef) -> BenchArm { BenchArm(id: id, kind: .bestOf3, model: model) }
    public static func threeLenses(_ id: String = "three-lenses", _ model: BenchModelRef) -> BenchArm { BenchArm(id: id, kind: .threeLenses, model: model) }
    public static func duo(_ id: String = "duo", _ a: BenchModelRef, _ b: BenchModelRef, editor: BenchModelRef) -> BenchArm {
        BenchArm(id: id, kind: .duo, a: a, b: b, editor: editor)
    }
    public static func table(_ id: String, preset: TableTier) -> BenchArm { BenchArm(id: id, kind: .table, preset: preset) }
    public static func fuseOf(_ id: String = "fuse", _ base: String) -> BenchArm { BenchArm(id: id, kind: .fuse, of: base) }
    public static func deep(_ id: String = "deep") -> BenchArm { BenchArm(id: id, kind: .deep) }

    /// Direct arms make plain-Markdown calls (solo: 1; self-refine: draft, critique, revise; best-of-3: three drafts, then the same model picks and polishes); the rest run the table engine.
    public var isDirect: Bool { kind == .solo || kind == .selfRefine || kind == .bestOf3 }

    public static let benchLimits = TableLimits(maxCalls: 28, perCallSeconds: 240, totalSeconds: 2400, tokenStop: 600_000, maxCostUSD: nil)

    /// Every seat this arm names explicitly (presets are resolved later and not listed).
    public var namedModels: [BenchModelRef] {
        ([model, a, b, editor].compactMap { $0 }) + (drafters ?? []) + (editors ?? []) + (auditors ?? [])
    }

    func validate() throws {
        guard id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$"#, options: .regularExpression) != nil else {
            throw SessionStoreError.invalid("Arm id '\(id)' must be 1 to 40 letters, digits, . _ -.")
        }
        func need(_ ok: Bool, _ what: String) throws {
            if !ok { throw SessionStoreError.invalid("Arm '\(id)' (\(kind.rawValue)) needs \(what).") }
        }
        switch kind {
        case .solo, .selfRefine, .bestOf3, .threeLenses: try need(model != nil, "a model")
        case .duo: try need(a != nil && b != nil && editor != nil, "a, b and editor")
        case .table: try need(preset != nil || (!(drafters ?? []).isEmpty && !(editors ?? []).isEmpty), "a preset or drafters and editors")
        case .fuse: try need(of != nil, "the id of the arm it forks (of)")
        case .deep: break
        }
    }

    /// The table setup for a task of the given mode, or nil for arms that make direct calls or fork another arm.
    /// `presets` resolves a tier to the preset setup (the CLI backs it by the model registry).
    public func setup(mode: TableMode, presets: (TableTier, TableMode) async throws -> TableSetup) async throws -> TableSetup? {
        let limits = self.limits ?? Self.benchLimits
        switch kind {
        case .solo, .selfRefine, .bestOf3, .fuse: return nil
        case .deep: return try await presets(.deep, mode)
        case .table:
            if let preset { return try await presets(preset, mode) }
            let drafters = (self.drafters ?? []).map { $0.seat() }
            let editors = (self.editors ?? []).map { $0.seat() }
            return TableSetup(mode: mode, tier: .balanced, drafters: drafters, editorPool: editors,
                              fixedEditor: fixedEditor ?? false, auditorPool: (auditors ?? []).map { $0.seat() },
                              challengeRounds: challengeRounds ?? 0, allowSameFamily: allowSameFamily ?? false,
                              limits: limits, combine: combine)
        case .threeLenses:
            let m = model!
            let seats = BenchLenses.all.prefix(3).enumerated().map { i, lens in
                m.seat(lens: lens, perspective: mode == .brainstorm ? TablePresets.perspectives[i] : nil)
            }
            return TableSetup(mode: mode, tier: .balanced, drafters: Array(seats), editorPool: [m.seat()],
                              fixedEditor: true, allowSameFamily: true, limits: limits, combine: combine)
        case .duo:
            return TableSetup(mode: mode, tier: .balanced, drafters: [a!.seat(), b!.seat()], editorPool: [editor!.seat()],
                              fixedEditor: true, limits: limits, combine: combine)
        }
    }

    /// The fuse arm's setup: the base arm's setup with the combine mode forced to fuse.
    static func fused(_ base: TableSetup) -> TableSetup { var s = base; s.combine = .fuse; return s }
}

public enum BenchLenses {
    /// Three different ways of looking at the same question for the one-model-three-lenses arm.
    public static let all: [TableLens] = [
        TableLens(id: "bench-skeptic", version: 1, title: "Skeptic",
                  promptText: "Look for what could go wrong first: hidden assumptions, failure modes, missing evidence. Be specific and fair."),
        TableLens(id: "bench-builder", version: 1, title: "Builder",
                  promptText: "Think like the person who has to build this next week: the smallest workable path, concrete steps, what to cut."),
        TableLens(id: "bench-user", version: 1, title: "User advocate",
                  promptText: "Think like the person who will live with the result: what they need, what confuses or costs them, what delights them."),
        TableLens(id: "bench-systems", version: 1, title: "Systems thinker",
                  promptText: "Look at how the parts interact over time: dependencies, feedback loops, second-order effects, what breaks at scale."),
        TableLens(id: "bench-economist", version: 1, title: "Economist",
                  promptText: "Weigh cost, effort and opportunity cost: what is the cheapest option that works, and what does each choice give up."),
    ]
}

/// The arms file: arms in run order, whether runTwice tasks run twice, and the arm the blind pairs compare against.
public struct BenchArmsFile: Codable, Equatable, Sendable {
    public var arms: [BenchArm]
    /// When true, tasks marked `runTwice` run every arm twice.
    public var repeatRunTwice: Bool
    public var reference: String?

    public init(arms: [BenchArm], repeatRunTwice: Bool = false, reference: String? = nil) {
        self.arms = arms; self.repeatRunTwice = repeatRunTwice; self.reference = reference
    }
    private enum CodingKeys: String, CodingKey { case arms, repeatRunTwice = "repeat", reference }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        arms = try c.decode([BenchArm].self, forKey: .arms)
        repeatRunTwice = try c.decodeIfPresent(Bool.self, forKey: .repeatRunTwice) ?? false
        reference = try c.decodeIfPresent(String.self, forKey: .reference)
    }

    public static func load(_ url: URL) throws -> BenchArmsFile {
        let data = try Data(contentsOf: url)
        let file: BenchArmsFile
        do { file = try JSONDecoder().decode(BenchArmsFile.self, from: data) }
        catch { throw SessionStoreError.invalid("The arms file is not valid: \(error.localizedDescription)") }
        try file.validate()
        return file
    }

    public func validate() throws {
        guard !arms.isEmpty, arms.count <= 16 else { throw SessionStoreError.invalid("An arms file needs 1 to 16 arms.") }
        for arm in arms { try arm.validate() }
        guard Set(arms.map(\.id)).count == arms.count else { throw SessionStoreError.invalid("Two arms share an id.") }
        for arm in arms where arm.kind == .fuse {
            guard let base = arms.first(where: { $0.id == arm.of }), !base.isDirect, base.kind != .fuse else {
                throw SessionStoreError.invalid("Arm '\(arm.id)' must fork a table arm listed in the same file.")
            }
        }
        if let reference, !arms.contains(where: { $0.id == reference }) { throw SessionStoreError.invalid("The reference arm '\(reference)' is not listed.") }
    }

    /// The arm the blind pairs compare the others against: `reference`, else a preset table arm, else the first arm.
    public var referenceArm: String {
        reference ?? arms.first { $0.kind == .table && $0.preset == .balanced }?.id ?? arms.first { $0.kind == .table }?.id ?? arms[0].id
    }
}
