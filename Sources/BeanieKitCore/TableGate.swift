import Foundation
import CryptoKit

/// A model-facing claim reference such as `B.3` (label B, claim 3; 0 = the draft's answer).
public struct TableRef: Equatable, Sendable {
    public var label: String
    public var index: Int
    /// `B.i2` names the second idea of draft B (brainstorm), not a claim.
    public var idea = false
    public static func parse(_ text: String) -> TableRef? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[0].allSatisfy({ $0 >= "A" && $0 <= "Z" }),
              parts[1].utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || $0 == 73 }) else { return nil }
        let idea = parts[1].hasPrefix("I")
        guard let index = Int(idea ? parts[1].dropFirst() : parts[1]), index >= (idea ? 1 : 0), index <= 99 else { return nil }
        return TableRef(label: String(parts[0]), index: index, idea: idea)
    }
}

public struct BordaResult: Equatable, Sendable {
    public var scores: [UUID: Int]
    /// Best first; `order[0]` is the spine.
    public var order: [UUID]
    /// R13: set when totals tie and a secondary rule decided the order.
    public var tieBreak: String?
}

/// Pure functions for ranking and the gate (design section 5, with R6 to R8, R13).
public enum TableGate {
    // MARK: Labels and shuffling

    /// Deterministic permutation: sorted by SHA256(runID + seed + salt + item), so fixtures replay exactly.
    public static func shuffled(_ ids: [UUID], runID: UUID, seed: UUID, salt: String = "") -> [UUID] {
        func key(_ id: UUID) -> String {
            SHA256.hash(data: Data((runID.uuidString + seed.uuidString + salt + id.uuidString).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        return ids.sorted { key($0) < key($1) }
    }
    public static func shuffled(_ seats: [TableSeat], runID: UUID, seed: UUID, salt: String = "") -> [TableSeat] {
        let order = shuffled(seats.map(\.id), runID: runID, seed: seed, salt: salt)
        return order.compactMap { id in seats.first { $0.id == id } }
    }
    /// A, B, C... in the given order.
    public static func labels(_ ordered: [UUID]) -> [(label: String, seat: UUID)] {
        ordered.enumerated().map { (String(UnicodeScalar(UInt8(65 + $0.offset))), $0.element) }
    }
    public static func labelMap(_ ordered: [UUID]) -> [String: UUID] {
        Dictionary(uniqueKeysWithValues: labels(ordered).map { ($0.label, $0.seat) })
    }

    // MARK: References (R6)

    public static func resolve(_ ref: String, labels: [String: UUID], drafts: [SeatDraft]) -> ClaimKey? {
        guard let parsed = TableRef.parse(ref), let seat = labels[parsed.label],
              let draft = drafts.first(where: { $0.seat == seat }),
              parsed.index <= (parsed.idea ? draft.payload.ideas?.count ?? 0 : draft.payload.claims.count) else { return nil }
        return ClaimKey(seat: seat, index: parsed.index, idea: parsed.idea)
    }
    public static func text(of key: ClaimKey, drafts: [SeatDraft]) -> String {
        guard let draft = drafts.first(where: { $0.seat == key.seat })?.payload else { return "" }
        if key.idea { return draft.ideas?.indices.contains(key.index - 1) == true ? draft.ideas![key.index - 1].title : "" }
        if key.index == 0 { return draft.answer }
        return draft.claims.indices.contains(key.index - 1) ? draft.claims[key.index - 1].text : ""
    }

    struct ResolvedObjection { var reviewer: UUID; var key: ClaimKey; var objection: ReviewObjection }
    static func objections(drafts: [SeatDraft], reviews: [SeatReview]) -> [ResolvedObjection] {
        reviews.flatMap { review in
            review.payload.objections.compactMap { o in
                resolve(o.ref, labels: review.labels, drafts: drafts).map { ResolvedObjection(reviewer: review.reviewer, key: $0, objection: o) }
            }
        }
    }

    // MARK: Label spaces

    /// Rewrites `X.n`, `X.in` and `Draft X` tokens in free text from one label space to another so text written
    /// under one shuffle never names a different draft in another call. Bare capitals such as the article "A" are left alone.
    public static func relabel(_ text: String, from source: [String: UUID], to target: [String: UUID]) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(\b[Dd][Rr][Aa][Ff][Tt][Ss]?\s+)?\b([A-D])(?:\.([iI]?\d{1,2}))?\b"#) else { return text }
        let ns = text as NSString
        var result = text as NSString
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let hasSuffix = m.range(at: 3).location != NSNotFound, hasPrefix = m.range(at: 1).location != NSNotFound
            guard hasSuffix || hasPrefix else { continue }
            let label = ns.substring(with: m.range(at: 2))
            let mapped = source[label].flatMap { seat in target.first { $0.value == seat }?.key } ?? "?"
            var out = hasPrefix ? ns.substring(with: m.range(at: 1)) : ""
            out += mapped
            if hasSuffix { out += "." + ns.substring(with: m.range(at: 3)) }
            result = result.replacingCharacters(in: m.range, with: out) as NSString
        }
        return result as String
    }

    // MARK: Central claims

    /// Central = the author marked it, or any reviewer filed a high objection against it.
    /// With none, the draft's `answer` (index 0) stands in as the one central claim.
    public static func centralClaims(draft: SeatDraft, drafts: [SeatDraft], reviews: [SeatReview]) -> [Int] {
        var result = Set(draft.payload.claims.indices.filter { draft.payload.claims[$0].central }.map { $0 + 1 })
        for o in objections(drafts: drafts, reviews: reviews)
        where o.key.seat == draft.seat && o.objection.severity == .high { result.insert(o.key.index) }
        return result.isEmpty ? [0] : result.sorted()
    }

    // MARK: Borda

    /// Each reviewer ranks the k = n-1 drafts it saw; position p (0-based) earns k-1-p points.
    /// Ties: fewer high-severity non-preference objections, then higher author strength, then seat order.
    public static func borda(seats: [TableSeat], drafts: [SeatDraft], reviews: [SeatReview]) throws -> BordaResult {
        let ids = seats.map(\.id)
        guard seats.count >= 3, reviews.count == seats.count, Set(reviews.map(\.reviewer)) == Set(ids) else {
            throw SessionStoreError.invalid("Borda needs three or four drafters and one review from each.")
        }
        return try score(seats: seats, drafts: drafts, reviews: reviews)
    }

    /// Borda over the seats left after the owner dropped some: reviews by dropped seats are ignored, and the
    /// dropped drafts are removed from every remaining ranking before scoring (two seats are enough here).
    public static func bordaRemaining(seats: [TableSeat], drafts: [SeatDraft], reviews: [SeatReview]) throws -> BordaResult {
        let ids = Set(seats.map(\.id))
        let kept = reviews.filter { ids.contains($0.reviewer) }.map { review -> SeatReview in
            var copy = review
            let shown = review.labels.filter { ids.contains($0.value) }
            copy.labels = shown
            copy.payload.ranking = review.payload.ranking.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { shown[$0] != nil }
            return copy
        }
        guard seats.count >= 2, kept.count == seats.count, Set(kept.map(\.reviewer)) == ids else {
            throw SessionStoreError.invalid("Borda needs one review from each remaining drafter.")
        }
        return try score(seats: seats, drafts: drafts, reviews: kept)
    }

    private static func score(seats: [TableSeat], drafts: [SeatDraft], reviews: [SeatReview]) throws -> BordaResult {
        let ids = seats.map(\.id)
        var scores = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        let k = seats.count - 1
        for review in reviews {
            let labelled = review.labels
            let normalised = review.payload.ranking.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
            guard labelled.count == k, Set(normalised) == Set(labelled.keys), normalised.count == k,
                  Set(labelled.values) == Set(ids).subtracting([review.reviewer]) else {
                throw SessionStoreError.invalid("A reviewer's ranking is not a permutation of the drafts it saw.")
            }
            for (position, label) in normalised.enumerated() { scores[labelled[label]!, default: 0] += k - 1 - position }
        }
        var severe = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        for o in objections(drafts: drafts, reviews: reviews)
        where o.objection.severity == .high && o.objection.kind != .preference { severe[o.key.seat, default: 0] += 1 }
        let position = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let strength = Dictionary(uniqueKeysWithValues: seats.map { ($0.id, $0.strength) })
        let order = ids.sorted { a, b in
            if scores[a]! != scores[b]! { return scores[a]! > scores[b]! }
            if severe[a]! != severe[b]! { return severe[a]! < severe[b]! }
            if strength[a]! != strength[b]! { return strength[a]! > strength[b]! }
            return position[a]! < position[b]!
        }
        var notes: [String] = []
        for (a, b) in zip(order, order.dropFirst()) where scores[a] == scores[b] {
            let rule = severe[a] != severe[b] ? "fewer high-severity objections"
                : (strength[a] != strength[b] ? "higher author strength" : "seat order")
            let name: (UUID) -> String = { id in seats.first { $0.id == id }?.model ?? id.uuidString }
            notes.append("Borda tie between \(name(a)) and \(name(b)) broken by \(rule).")
        }
        return BordaResult(scores: scores, order: order, tieBreak: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    // MARK: Gate

    /// Opens if any of: (a) the top two disagree on a central claim, (b) a high non-preference objection
    /// stands against the spine, (c) a sourced minority claim has no sourced counterpart in the spine.
    /// Two-seat tables use both drafts for (a), either draft for (b) and both directions for (c); the
    /// gate only records there (challenge rounds are 0).
    /// The label an editor named as its spine, read leniently: "A", "a", "Draft A", "DRAFT A.", "(B)" all name the
    /// label; anything else stays as written (and then fails validation as before).
    public static func spineLabel(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for prefix in ["DRAFT", "LABEL", "SEAT"] where text.hasPrefix(prefix) {
            let rest = text.dropFirst(prefix.count)
            if rest.first.map({ $0 == " " || $0 == ":" || $0 == "-" || $0 == "_" }) == true { text = String(rest); break }
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return trimmed.count == 1 ? trimmed : raw.trimmingCharacters(in: .whitespaces).uppercased()
    }

    public static func gate(seats: [TableSeat], drafts: [SeatDraft], reviews: [SeatReview], order: [UUID]) -> GateDecision {
        let twoSeat = seats.count == 2
        let objs = objections(drafts: drafts, reviews: reviews)
        var central: [UUID: Set<Int>] = [:]
        for d in drafts { central[d.seat] = Set(centralClaims(draft: d, drafts: drafts, reviews: reviews)) }
        var contested: [ContestedClaim] = [], reasons: [String] = []
        func add(_ key: ClaimKey, objector: UUID?, _ objection: String, rule: String) {
            guard !contested.contains(where: { $0.key == key && $0.rule == rule }) else { return }
            contested.append(ContestedClaim(author: key.seat, key: key, text: text(of: key, drafts: drafts),
                                            objector: objector, objection: objection, rule: rule))
        }
        func reason(_ text: String) { if !reasons.contains(text) { reasons.append(text) } }
        guard order.count >= 2 else { return GateDecision(open: false, reasons: [], contested: []) }
        let first = order[0], second = order[1]

        // (a) top-two disagreement.
        for o in objs where o.objection.kind != .preference && o.objection.severity >= .medium
            && ((o.reviewer == first && o.key.seat == second) || (o.reviewer == second && o.key.seat == first))
            && central[o.key.seat]?.contains(o.key.index) == true {
            add(o.key, objector: o.reviewer, o.objection.text, rule: "a")
            reason("The top two drafts disagree on a central claim.")
        }
        for review in reviews {
            for conflict in review.payload.conflicts {
                guard let a = resolve(conflict.a, labels: review.labels, drafts: drafts),
                      let b = resolve(conflict.b, labels: review.labels, drafts: drafts),
                      Set([a.seat, b.seat]) == Set([first, second]),
                      central[a.seat]?.contains(a.index) == true, central[b.seat]?.contains(b.index) == true else { continue }
                add(a, objector: review.reviewer, conflict.note, rule: "a"); add(b, objector: review.reviewer, conflict.note, rule: "a")
                reason("The top two drafts disagree on a central claim.")
            }
        }
        // (b) unanswered high objection against the spine (either draft on two-seat tables).
        let spineSet: Set<UUID> = twoSeat ? Set(order.prefix(2)) : [first]
        for o in objs where o.objection.severity == .high && o.objection.kind != .preference && spineSet.contains(o.key.seat) {
            add(o.key, objector: o.reviewer, o.objection.text, rule: "b")
            reason("A high-severity objection to the spine is unanswered.")
        }
        // (c) sourced minority claim (topic ids only; null topics never trigger).
        let pairs: [(spine: UUID, other: UUID)] = twoSeat ? [(first, second), (second, first)] : order.dropFirst().map { (first, $0) }
        for (spine, other) in pairs {
            guard let spineDraft = drafts.first(where: { $0.seat == spine }), let otherDraft = drafts.first(where: { $0.seat == other }) else { continue }
            let spineTopics = Set(spineDraft.payload.claims.filter { !$0.sources.isEmpty }.compactMap(\.topic))
            for index in central[other] ?? [] where index >= 1 {
                let claim = otherDraft.payload.claims[index - 1]
                guard !claim.sources.isEmpty, let topic = claim.topic, !spineTopics.contains(topic) else { continue }
                add(ClaimKey(seat: other, index: index), objector: nil, "Sourced claim on \(topic) has no sourced counterpart.", rule: "c")
                reason("A sourced minority claim has no counterpart in the spine.")
            }
        }
        return GateDecision(open: !contested.isEmpty, reasons: reasons, contested: contested)
    }

    // MARK: Role choices (R8)

    /// `setup.gavel` if set and not the spine author, else the strongest drafter from another family
    /// than the spine author. Nil when no such seat exists. `note` records a fallback.
    public static func gavel(setup: TableSetup, spine: UUID?) -> (seat: UUID?, note: String?) {
        guard let spineSeat = setup.drafters.first(where: { $0.id == spine }) else { return (nil, nil) }
        var note: String?
        if let chosen = setup.gavel {
            if chosen != spineSeat.id { return (chosen, nil) }
            note = "Chosen gavel is the spine author; fell back to the automatic gavel."
        }
        let auto = setup.drafters.enumerated()
            .filter { $0.element.family != spineSeat.family }
            .sorted { ($0.element.strength, -$0.offset) > ($1.element.strength, -$1.offset) }.first?.element.id
        return (auto, note)
    }

    /// Fixed editor: `editorPool[0]`. Otherwise the first pool seat from another family than the spine
    /// author; with `allowSameFamily` and no such seat, the first pool seat, recorded.
    public static func editor(setup: TableSetup, spine: TableSeat?) -> (seat: TableSeat, note: String?)? {
        guard let first = setup.editorPool.first else { return nil }
        if setup.fixedEditor { return (first, nil) }
        guard let spine else { return nil }
        if let seat = setup.editorPool.first(where: { $0.family != spine.family }) { return (seat, nil) }
        return setup.allowSameFamily ? (first, "same-family editor (owner allowed)") : nil
    }

    /// First auditor from a family other than the editor's; nil means code checks only.
    public static func auditor(setup: TableSetup, editor: TableSeat) -> TableSeat? {
        setup.auditorPool.first { $0.family != editor.family }
    }
}
