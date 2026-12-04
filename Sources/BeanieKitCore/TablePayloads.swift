import Foundation

// Roundtable protocol v2 ("Table"): parsed model replies with their bounds, and the JSON reply parser.
// Split from TableProtocol.swift; rules come from docs/roundtable/M1_DESIGN.md, with section 9 (revisions) overriding.

// MARK: - Payloads (parsed model replies, with bounds)

public protocol TablePayload: Codable, Equatable, Sendable {
    /// Raw reply size cap in bytes (R1).
    static var maxReplyBytes: Int { get }
    /// Raw reply size cap when the run carries code context; replies that cite `file:line` run longer.
    static var maxContextReplyBytes: Int { get }
    func validate() throws
}

public extension TablePayload {
    static var maxContextReplyBytes: Int { maxReplyBytes }
    /// The reply cap for one call: the larger code-context cap only when the run shares code.
    static func replyLimit(hasContext: Bool) -> Int { hasContext ? maxContextReplyBytes : maxReplyBytes }
}

public enum TableObjectionKind: String, Codable, Sendable { case factual, feasibility, safety, tradeoff, preference }
public enum TableSeverity: String, Codable, Sendable, Comparable {
    case low, medium, high
    private var rank: Int { self == .low ? 0 : (self == .medium ? 1 : 2) }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}
public enum TableStance: String, Codable, Sendable { case concede, rebut, dissent }
public enum TableAuditKind: String, Codable, Sendable { case charter, contradiction, unsupported, constraint }

private enum Bounds {
    static func text(_ value: String?, _ name: String, max: Int = 4096) throws {
        guard (value?.utf8.count ?? 0) <= max else { throw SessionStoreError.invalid("\(name) is too long.") }
    }
    static func texts(_ values: [String], _ name: String, count: Int = 20) throws {
        guard values.count <= count else { throw SessionStoreError.invalid("Too many \(name).") }
        for value in values { try text(value, name) }
    }
    static func bytes(_ parts: [String?], max: Int, _ name: String) throws {
        let total = parts.reduce(0) { $0 + ($1?.utf8.count ?? 0) }
        guard total <= max else { throw SessionStoreError.invalid("\(name) content is too large (\(total) > \(max) bytes).") }
    }
}

private extension KeyedDecodingContainer {
    func list<T: Decodable>(_ key: Key) throws -> [T] { try decodeIfPresent([T].self, forKey: key) ?? [] }
    func string(_ key: Key) throws -> String { try decodeIfPresent(String.self, forKey: key) ?? "" }
}

public struct TableSource: Codable, Equatable, Sendable {
    public var url: String
    public var quote: String?
    public init(url: String, quote: String? = nil) { self.url = url; self.quote = quote }
    fileprivate func validate() throws {
        guard !url.isEmpty, url.utf8.count <= 2048, (quote?.utf8.count ?? 0) <= 1024 else {
            throw SessionStoreError.invalid("Invalid source reference.")
        }
    }
}

public struct DraftClaim: Codable, Equatable, Sendable {
    public var text: String
    public var central: Bool
    public var topic: String?
    public var sources: [TableSource]
    public init(text: String, central: Bool = false, topic: String? = nil, sources: [TableSource] = []) {
        self.text = text; self.central = central; self.topic = topic; self.sources = sources
    }
    private enum CodingKeys: String, CodingKey { case text, central, topic, sources }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        central = try c.decodeIfPresent(Bool.self, forKey: .central) ?? false
        topic = try c.decodeIfPresent(String.self, forKey: .topic)
        sources = try c.list(.sources)
    }
}

public struct TableIdea: Codable, Equatable, Sendable {
    public var title: String
    public var pitch: String
    public var from: [String]
    public init(title: String, pitch: String, from: [String] = []) { self.title = title; self.pitch = pitch; self.from = from }
    private enum CodingKeys: String, CodingKey { case title, pitch, from }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title); pitch = try c.string(.pitch); from = try c.list(.from)
    }
}

public struct DraftPayload: TablePayload {
    public static let maxReplyBytes = 16_000
    public var answer: String
    public var claims: [DraftClaim]
    public var alternatives: [String]
    public var risks: [String]
    public var openQuestions: [String]
    public var ideas: [TableIdea]?
    public init(answer: String, claims: [DraftClaim] = [], alternatives: [String] = [], risks: [String] = [],
                openQuestions: [String] = [], ideas: [TableIdea]? = nil) {
        self.answer = answer; self.claims = claims; self.alternatives = alternatives; self.risks = risks
        self.openQuestions = openQuestions; self.ideas = ideas
    }
    private enum CodingKeys: String, CodingKey { case answer, claims, alternatives, risks, openQuestions, ideas }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = try c.decode(String.self, forKey: .answer); claims = try c.list(.claims)
        alternatives = try c.list(.alternatives); risks = try c.list(.risks); openQuestions = try c.list(.openQuestions)
        ideas = try c.decodeIfPresent([TableIdea].self, forKey: .ideas)
    }
    public func validate() throws {
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SessionStoreError.invalid("The draft has no answer.")
        }
        guard claims.count <= 40, (ideas?.count ?? 0) <= 20 else { throw SessionStoreError.invalid("Too many claims or ideas.") }
        try Bounds.text(answer, "answer")
        for claim in claims {
            try Bounds.text(claim.text, "claim")
            guard claim.sources.count <= 5 else { throw SessionStoreError.invalid("Too many sources on one claim.") }
            for source in claim.sources { try source.validate() }
        }
        try Bounds.texts(alternatives, "alternatives"); try Bounds.texts(risks, "risks")
        try Bounds.texts(openQuestions, "open questions")
        for idea in ideas ?? [] { try Bounds.text(idea.title, "idea title", max: 300); try Bounds.text(idea.pitch, "idea pitch") }
        var parts: [String?] = [answer]
        for claim in claims { parts.append(claim.text); for s in claim.sources { parts += [s.url, s.quote] } }
        parts += (alternatives + risks + openQuestions) as [String?]
        for idea in ideas ?? [] { parts += [idea.title, idea.pitch] }
        try Bounds.bytes(parts, max: TablePlan.maxDraftContentBytes, "Draft")
    }
    /// Brainstorm drafts must carry an idea list.
    public func requireIdeas() throws {
        guard let ideas, !ideas.isEmpty else { throw SessionStoreError.invalid("Brainstorm drafts need an ideas list.") }
    }
}

public struct ReviewObjection: Codable, Equatable, Sendable {
    public var ref: String
    public var kind: TableObjectionKind
    public var severity: TableSeverity
    public var text: String
    public init(ref: String, kind: TableObjectionKind, severity: TableSeverity, text: String) {
        self.ref = ref; self.kind = kind; self.severity = severity; self.text = text
    }
    private enum CodingKeys: String, CodingKey { case ref, kind, severity, text }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref); kind = try c.decode(TableObjectionKind.self, forKey: .kind)
        severity = try c.decode(TableSeverity.self, forKey: .severity); text = try c.string(.text)
    }
}
public struct ReviewConflict: Codable, Equatable, Sendable {
    public var a: String
    public var b: String
    public var note: String
    public init(a: String, b: String, note: String = "") { self.a = a; self.b = b; self.note = note }
    private enum CodingKeys: String, CodingKey { case a, b, note }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        a = try c.decode(String.self, forKey: .a); b = try c.decode(String.self, forKey: .b); note = try c.string(.note)
    }
}
public struct ReviewPadding: Codable, Equatable, Sendable {
    public var draft: String
    public var note: String
    public init(draft: String, note: String = "") { self.draft = draft; self.note = note }
    private enum CodingKeys: String, CodingKey { case draft, note }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        draft = try c.decode(String.self, forKey: .draft); note = try c.string(.note)
    }
}

public struct ReviewPayload: TablePayload {
    public static let maxReplyBytes = 4_000
    public var ranking: [String]
    public var objections: [ReviewObjection]
    public var conflicts: [ReviewConflict]
    public var padding: [ReviewPadding]
    public var summary: String
    public init(ranking: [String], objections: [ReviewObjection] = [], conflicts: [ReviewConflict] = [],
                padding: [ReviewPadding] = [], summary: String = "") {
        self.ranking = ranking; self.objections = objections; self.conflicts = conflicts
        self.padding = padding; self.summary = summary
    }
    private enum CodingKeys: String, CodingKey { case ranking, objections, conflicts, padding, summary }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ranking = try c.decode([String].self, forKey: .ranking); objections = try c.list(.objections)
        conflicts = try c.list(.conflicts); padding = try c.list(.padding); summary = try c.string(.summary)
    }
    public func validate() throws {
        guard (1...3).contains(ranking.count), objections.count <= 24, conflicts.count <= 8, padding.count <= 8 else {
            throw SessionStoreError.invalid("Review has too many or too few entries.")
        }
        try Bounds.text(summary, "summary", max: 2048)
        for o in objections { try Bounds.text(o.text, "objection") }
    }
    /// Ranking must be a permutation of the labels shown to this reviewer.
    public func validateRanking(labels: Set<String>) throws {
        let normalised = ranking.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        guard Set(normalised) == labels, normalised.count == labels.count else {
            throw SessionStoreError.invalid("Ranking must list each of the labels \(labels.sorted().joined(separator: ", ")) exactly once.")
        }
    }
}

public struct GavelChallenge: Codable, Equatable, Sendable {
    public var ref: String
    public var challenge: String
    public var evidence: String?
    public var press: Bool?
    public init(ref: String, challenge: String, evidence: String? = nil, press: Bool? = nil) {
        self.ref = ref; self.challenge = challenge; self.evidence = evidence; self.press = press
    }
    private enum CodingKeys: String, CodingKey { case ref, challenge, evidence, press }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref); challenge = try c.string(.challenge)
        evidence = try c.decodeIfPresent(String.self, forKey: .evidence)
        press = try c.decodeIfPresent(Bool.self, forKey: .press)
    }
}
/// Round 1 returns `challenges`; round 2 returns `rulings` (only refs whose author rebutted).
public struct GavelPayload: TablePayload {
    public static let maxReplyBytes = 4_000
    public var challenges: [GavelChallenge]
    public var rulings: [GavelChallenge]
    /// Which of the two keys the reply carried; `{}` is never a valid gavel reply. Not encoded.
    public private(set) var presentKeys: Set<String> = ["challenges", "rulings"]
    public init(challenges: [GavelChallenge] = [], rulings: [GavelChallenge] = []) {
        self.challenges = challenges; self.rulings = rulings
    }
    private enum CodingKeys: String, CodingKey { case challenges, rulings }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presentKeys = Set(c.allKeys.map(\.stringValue))
        guard !presentKeys.isEmpty else { throw SessionStoreError.invalid("Missing field 'challenges' or 'rulings'.") }
        challenges = try c.list(.challenges); rulings = try c.list(.rulings)
    }
    public func require(round: Int) throws {
        let key = round == 1 ? "challenges" : "rulings"
        guard presentKeys.contains(key) else { throw SessionStoreError.invalid("Missing field '\(key)'.") }
    }
    public func validate() throws {
        guard challenges.count <= 12, rulings.count <= 12 else { throw SessionStoreError.invalid("Too many challenges.") }
        for item in challenges + rulings { try Bounds.text(item.challenge, "challenge"); try Bounds.text(item.evidence, "evidence") }
    }
}

public struct AuthorResponse: Codable, Equatable, Sendable {
    public var ref: String
    public var stance: TableStance
    public var text: String
    public var sources: [TableSource]
    public init(ref: String, stance: TableStance, text: String = "", sources: [TableSource] = []) {
        self.ref = ref; self.stance = stance; self.text = text; self.sources = sources
    }
    private enum CodingKeys: String, CodingKey { case ref, stance, text, sources }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref); stance = try c.decode(TableStance.self, forKey: .stance)
        text = try c.string(.text); sources = try c.list(.sources)
    }
}
public struct AuthorResponsePayload: TablePayload {
    public static let maxReplyBytes = 4_000
    public var responses: [AuthorResponse]
    public init(responses: [AuthorResponse]) { self.responses = responses }
    public func validate() throws {
        guard (1...12).contains(responses.count) else { throw SessionStoreError.invalid("Responses must answer the challenged claims.") }
        for r in responses {
            try Bounds.text(r.text, "response")
            guard r.sources.count <= 5 else { throw SessionStoreError.invalid("Too many sources.") }
            for s in r.sources { try s.validate() }
        }
    }
}

public struct EditSection: Codable, Equatable, Sendable {
    public var heading: String
    public var body: String
    public init(heading: String, body: String) { self.heading = heading; self.body = body }
    private enum CodingKeys: String, CodingKey { case heading, body }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        heading = try c.string(.heading); body = try c.string(.body)
    }
}
public struct EditClaim: Codable, Equatable, Sendable {
    public var text: String
    public var support: [String]
    public var sources: [TableSource]
    public init(text: String, support: [String] = [], sources: [TableSource] = []) {
        self.text = text; self.support = support; self.sources = sources
    }
    private enum CodingKeys: String, CodingKey { case text, support, sources }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text); support = try c.list(.support); sources = try c.list(.sources)
    }
}
public struct EditMarginNote: Codable, Equatable, Sendable {
    public var claim: String
    public var dissent: String
    public var by: String
    public var evidence: String?
    public var ruling: String?
    public init(claim: String, dissent: String, by: String = "", evidence: String? = nil, ruling: String? = nil) {
        self.claim = claim; self.dissent = dissent; self.by = by; self.evidence = evidence; self.ruling = ruling
    }
    private enum CodingKeys: String, CodingKey { case claim, dissent, by, evidence, ruling }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        claim = try c.string(.claim); dissent = try c.string(.dissent); by = try c.string(.by)
        evidence = try c.decodeIfPresent(String.self, forKey: .evidence)
        ruling = try c.decodeIfPresent(String.self, forKey: .ruling)
    }
}
public struct EditGraft: Codable, Equatable, Sendable {
    public var from: String
    public var note: String
    public init(from: String, note: String = "") { self.from = from; self.note = note }
    private enum CodingKeys: String, CodingKey { case from, note }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decode(String.self, forKey: .from); note = try c.string(.note)
    }
}
public struct EditPick: Codable, Equatable, Sendable {
    public var title: String
    public var reasons: String
    public init(title: String, reasons: String) { self.title = title; self.reasons = reasons }
}

public struct EditPayload: TablePayload {
    /// A full revised document from a high-effort editor ran past 24 KB live (23 Nov); the v2 wrapper maximum is 40 KB.
    public static let maxReplyBytes = 40_000
    /// Draft label the editor used as the spine (fixed-editor two-seat tables must report it).
    public var spine: String?
    public var title: String
    public var answer: String
    public var sections: [EditSection]
    public var claims: [EditClaim]
    public var risks: [String]
    public var alternatives: [String]
    public var marginNotes: [EditMarginNote]
    public var grafts: [EditGraft]
    public var ideas: [TableIdea]?
    public var shortlist: [String]?
    public var pick: EditPick?
    public init(spine: String? = nil, title: String = "", answer: String, sections: [EditSection] = [],
                claims: [EditClaim] = [], risks: [String] = [], alternatives: [String] = [],
                marginNotes: [EditMarginNote] = [], grafts: [EditGraft] = [], ideas: [TableIdea]? = nil,
                shortlist: [String]? = nil, pick: EditPick? = nil) {
        self.spine = spine; self.title = title; self.answer = answer; self.sections = sections; self.claims = claims
        self.risks = risks; self.alternatives = alternatives; self.marginNotes = marginNotes; self.grafts = grafts
        self.ideas = ideas; self.shortlist = shortlist; self.pick = pick
    }
    private enum CodingKeys: String, CodingKey {
        case spine, title, answer, sections, claims, risks, alternatives, marginNotes, grafts, ideas, shortlist, pick
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spine = try c.decodeIfPresent(String.self, forKey: .spine); title = try c.string(.title)
        answer = try c.decode(String.self, forKey: .answer); sections = try c.list(.sections); claims = try c.list(.claims)
        risks = try c.list(.risks); alternatives = try c.list(.alternatives); marginNotes = try c.list(.marginNotes)
        grafts = try c.list(.grafts); ideas = try c.decodeIfPresent([TableIdea].self, forKey: .ideas)
        shortlist = try c.decodeIfPresent([String].self, forKey: .shortlist)
        pick = try c.decodeIfPresent(EditPick.self, forKey: .pick)
    }
    public func validate() throws {
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SessionStoreError.invalid("The edit has no answer.") }
        guard sections.count <= 20, claims.count <= 60, marginNotes.count <= 30, grafts.count <= 60,
              (ideas?.count ?? 0) <= 20, (shortlist?.count ?? 0) <= 20 else { throw SessionStoreError.invalid("The edit has too many entries.") }
        try Bounds.text(title, "title", max: 300); try Bounds.text(answer, "answer")
        try Bounds.texts(risks, "risks"); try Bounds.texts(alternatives, "alternatives")
        for s in sections { try Bounds.text(s.heading, "heading", max: 300); try Bounds.text(s.body, "section") }
        for c in claims {
            try Bounds.text(c.text, "claim")
            guard c.support.count <= 12, c.sources.count <= 5 else { throw SessionStoreError.invalid("Too many tags on one claim.") }
            for s in c.sources { try s.validate() }
        }
        for m in marginNotes { try Bounds.text(m.claim, "margin note"); try Bounds.text(m.dissent, "margin note") }
        var parts: [String?] = [title, answer]
        parts += (risks + alternatives) as [String?]
        for s in sections { parts += [s.heading, s.body] }
        for c in claims { parts.append(c.text); for s in c.sources { parts += [s.url, s.quote] } }
        for m in marginNotes { parts += [m.claim, m.dissent, m.by, m.evidence, m.ruling] }
        parts += grafts.map { $0.note as String? }
        for idea in ideas ?? [] { parts += [idea.title, idea.pitch] }
        parts += (shortlist ?? []) as [String?]
        parts += [pick?.title, pick?.reasons]
        try Bounds.bytes(parts, max: Self.maxReplyBytes, "Edit")
    }
    /// All text a reader sees, for code checks.
    public var visibleText: String {
        ([title, answer] + sections.flatMap { [$0.heading, $0.body] } + claims.map(\.text) + risks + alternatives
            + (ideas ?? []).flatMap { [$0.title, $0.pitch] } + (shortlist ?? []) + [pick?.title ?? "", pick?.reasons ?? ""])
            .joined(separator: "\n")
    }
}

public struct AuditFinding: Codable, Equatable, Sendable {
    public var kind: TableAuditKind
    public var severity: TableSeverity
    public var text: String
    public var fix: String
    public init(kind: TableAuditKind, severity: TableSeverity, text: String, fix: String = "") {
        self.kind = kind; self.severity = severity; self.text = text; self.fix = fix
    }
    private enum CodingKeys: String, CodingKey { case kind, severity, text, fix }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(TableAuditKind.self, forKey: .kind); severity = try c.decode(TableSeverity.self, forKey: .severity)
        text = try c.string(.text); fix = try c.string(.fix)
    }
}
public struct AuditPayload: TablePayload {
    public static let maxReplyBytes = 4_000
    /// With code context each finding cites `file:line` and quotes the code; 4,000 bytes paused the M13 live audit.
    /// The fix prompt's findings allowance (`TablePlan.promptEstimate`) is this value, so raising it raises that too.
    public static let maxContextReplyBytes = 12_000
    public var findings: [AuditFinding]
    public init(findings: [AuditFinding] = []) { self.findings = findings }
    private enum CodingKeys: String, CodingKey { case findings }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        findings = try c.decode([AuditFinding].self, forKey: .findings)
    }
    public func validate() throws {
        guard findings.count <= 20 else { throw SessionStoreError.invalid("Too many audit findings.") }
        for f in findings { try Bounds.text(f.text, "finding"); try Bounds.text(f.fix, "fix") }
    }
    /// Findings that trigger the single fix pass.
    public var actionable: [AuditFinding] { findings.filter { $0.severity >= .medium } }
}

// MARK: - Parsing

public enum TableJSON {
    /// Strip ``` fences, take the outermost `{...}`, decode and validate. Errors are short and
    /// readable because they are shown to the model in the repair prompt.
    public static func parse<T: TablePayload>(_ text: String, as type: T.Type = T.self, limit: Int? = nil) throws -> T {
        let limit = limit ?? T.maxReplyBytes
        guard text.utf8.count <= limit else {
            throw SessionStoreError.invalid("Reply is \(text.utf8.count) bytes; the limit is \(limit). Shorten it.")
        }
        guard let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last else {
            throw SessionStoreError.invalid("No JSON object found in the reply.")
        }
        // Fences sit outside the outermost braces, so slicing removes them.
        let slice = String(text[first...last])
        do {
            let value = try JSONDecoder().decode(T.self, from: Data(slice.utf8))
            try value.validate()
            return value
        } catch let error as DecodingError {
            throw SessionStoreError.invalid(describe(error))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context):
            let at = path(context)
            return "Missing field '\(key.stringValue)'" + (at.isEmpty ? "." : " in \(at).")
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "Wrong type or value at '\(path(context))'."
        case .dataCorrupted(let context):
            return "Invalid JSON" + (path(context).isEmpty ? "." : " at '\(path(context))'.")
        @unknown default: return "Invalid JSON."
        }
    }
}
