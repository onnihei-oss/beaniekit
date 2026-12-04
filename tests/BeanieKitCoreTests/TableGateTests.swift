import XCTest
@testable import BeanieKitCore

final class TableGateTests: XCTestCase {
    private let a = TableFix.seat(.claude, "claude-opus-5-5", 1, strength: 59)
    private let b = TableFix.seat(.codex, "gpt-6.2-sol", 2, strength: 57)
    private let c = TableFix.seat(.openrouter, "moonshotai/kimi-k3.1-pro", 3, strength: 46)
    private let d = TableFix.seat(.openrouter, "google/gemini-4-carbon", 4, strength: 60)

    private func draft(_ seat: TableSeat, claims: [DraftClaim]? = nil) -> SeatDraft {
        SeatDraft(seat: seat.id, payload: DraftPayload(answer: "answer \(seat.model)",
                                                       claims: claims ?? [DraftClaim(text: "claim \(seat.model)", central: true)]))
    }
    /// A review by `reviewer` of `sees` (in the order shown: A, B, ...), ranking by indices into `sees`.
    private func review(_ reviewer: TableSeat, sees: [TableSeat], rank: [Int], objections: [ReviewObjection] = [],
                        conflicts: [ReviewConflict] = []) -> SeatReview {
        let labels = TableGate.labels(sees.map(\.id))
        return SeatReview(reviewer: reviewer.id, labels: TableGate.labelMap(sees.map(\.id)),
                          payload: ReviewPayload(ranking: rank.map { labels[$0].label }, objections: objections, conflicts: conflicts))
    }
    private func objection(_ ref: String, _ kind: TableObjectionKind = .factual, _ severity: TableSeverity = .high) -> ReviewObjection {
        ReviewObjection(ref: ref, kind: kind, severity: severity, text: "objection to \(ref)")
    }
    /// Three seats; a leads (a sees [b, c], b sees [a, c], c sees [a, b]).
    private func threeSeatReviews(extra: [UUID: [ReviewObjection]] = [:], conflicts: [UUID: [ReviewConflict]] = [:]) -> [SeatReview] {
        [review(a, sees: [b, c], rank: [0, 1], objections: extra[a.id] ?? [], conflicts: conflicts[a.id] ?? []),
         review(b, sees: [a, c], rank: [0, 1], objections: extra[b.id] ?? [], conflicts: conflicts[b.id] ?? []),
         review(c, sees: [a, b], rank: [0, 1], objections: extra[c.id] ?? [], conflicts: conflicts[c.id] ?? [])]
    }

    // MARK: Shuffle and labels

    func testShuffleIsDeterministicPermutationThatVariesBySeed() {
        let ids = (1...4).map { TableFix.id($0) }, run = TableFix.id(500)
        let first = TableGate.shuffled(ids, runID: run, seed: TableFix.id(1))
        XCTAssertEqual(first, TableGate.shuffled(ids, runID: run, seed: TableFix.id(1)))
        XCTAssertEqual(Set(first), Set(ids))
        let orders = Set((1...8).map { TableGate.shuffled(ids, runID: run, seed: TableFix.id($0)) })
        XCTAssertGreaterThan(orders.count, 1)
        XCTAssertEqual(TableGate.labels(ids).map(\.label), ["A", "B", "C", "D"])
    }

    func testRefParsingAndResolution() {
        XCTAssertEqual(TableRef.parse(" b.3 "), TableRef(label: "B", index: 3))
        for bad in ["B", "B.", "3.B", "B.x", "BBB.1", "B.1.2", ""] { XCTAssertNil(TableRef.parse(bad), bad) }
        let drafts = [draft(a), draft(b)]
        let labels = TableGate.labelMap([a.id, b.id])
        XCTAssertEqual(TableGate.resolve("A.0", labels: labels, drafts: drafts), ClaimKey(seat: a.id, index: 0))
        XCTAssertEqual(TableGate.resolve("B.1", labels: labels, drafts: drafts), ClaimKey(seat: b.id, index: 1))
        XCTAssertNil(TableGate.resolve("B.2", labels: labels, drafts: drafts))
        XCTAssertNil(TableGate.resolve("C.1", labels: labels, drafts: drafts))
    }

    // MARK: Borda

    func testBordaThreeSeats() throws {
        let drafts = [draft(a), draft(b), draft(c)]
        let result = try TableGate.borda(seats: [a, b, c], drafts: drafts, reviews: threeSeatReviews())
        XCTAssertEqual(result.scores, [a.id: 2, b.id: 1, c.id: 0])
        XCTAssertEqual(result.order, [a.id, b.id, c.id])
        XCTAssertNil(result.tieBreak)
    }

    func testBordaFourSeatsGivesTwoOneZeroPointsPerReviewer() throws {
        let drafts = [draft(a), draft(b), draft(c), draft(d)]
        let reviews = [review(a, sees: [d, c, b], rank: [0, 1, 2]), review(b, sees: [d, c, a], rank: [0, 1, 2]),
                       review(c, sees: [d, b, a], rank: [0, 1, 2]), review(d, sees: [a, b, c], rank: [2, 1, 0])]
        let result = try TableGate.borda(seats: [a, b, c, d], drafts: drafts, reviews: reviews)
        // d: 2+2+2 = 6 (ranked first by a, b, c); c: 1+1+2 = 4 (d ranks c first); b: 0+1+1 = 2... computed below.
        XCTAssertEqual(result.scores[d.id], 6)
        XCTAssertEqual(result.scores[c.id], 1 + 1 + 2)
        XCTAssertEqual(result.scores[b.id], 0 + 1 + 1)
        XCTAssertEqual(result.scores[a.id], 0 + 0 + 0)
        XCTAssertEqual(result.order, [d.id, c.id, b.id, a.id])
        XCTAssertEqual(result.scores.values.reduce(0, +), 4 * 3, "every reviewer hands out 2+1+0")
    }

    private func cycle(objections: [UUID: [ReviewObjection]] = [:]) -> [SeatReview] {
        // a ranks b>c, b ranks c>a, c ranks a>b: every seat scores exactly 1.
        [review(a, sees: [b, c], rank: [0, 1], objections: objections[a.id] ?? []),
         review(b, sees: [a, c], rank: [1, 0], objections: objections[b.id] ?? []),
         review(c, sees: [a, b], rank: [0, 1], objections: objections[c.id] ?? [])]
    }

    func testBordaTieBrokenByAuthorStrengthAndRecorded() throws {
        let result = try TableGate.borda(seats: [c, b, a], drafts: [draft(c), draft(b), draft(a)], reviews: cycle())
        XCTAssertEqual(Set(result.scores.values), [1])
        XCTAssertEqual(result.order, [a.id, b.id, c.id], "59 > 57 > 46")
        XCTAssertTrue(result.tieBreak?.contains("higher author strength") == true)
    }

    func testBordaTieBrokenFirstByFewerHighNonPreferenceObjections() throws {
        // A high factual objection against a's claim (seen by b as label A) drops a below the others.
        let reviews = cycle(objections: [b.id: [objection("A.1", .factual, .high)]])
        let result = try TableGate.borda(seats: [a, b, c], drafts: [draft(a), draft(b), draft(c)], reviews: reviews)
        XCTAssertEqual(result.order, [b.id, c.id, a.id])
        XCTAssertTrue(result.tieBreak?.contains("fewer high-severity objections") == true)
        // A preference objection does not count against the author.
        let pref = cycle(objections: [b.id: [objection("A.1", .preference, .high)]])
        let order = try TableGate.borda(seats: [a, b, c], drafts: [draft(a), draft(b), draft(c)], reviews: pref).order
        XCTAssertEqual(order, [a.id, b.id, c.id])
    }

    func testBordaTieFinallyFallsBackToSeatOrder() throws {
        let equal = [TableFix.seat(.claude, "claude-opus-5-5", 1, strength: 50), TableFix.seat(.codex, "gpt-6.2-sol", 2, strength: 50),
                     TableFix.seat(.openrouter, "moonshotai/kimi-k3.1-pro", 3, strength: 50)]
        let reviews = [review(equal[0], sees: [equal[1], equal[2]], rank: [0, 1]), review(equal[1], sees: [equal[0], equal[2]], rank: [1, 0]),
                       review(equal[2], sees: [equal[0], equal[1]], rank: [0, 1])]
        let result = try TableGate.borda(seats: equal, drafts: equal.map { draft($0) }, reviews: reviews)
        XCTAssertEqual(result.order, equal.map(\.id))
        XCTAssertTrue(result.tieBreak?.contains("seat order") == true)
    }

    func testBordaRejectsInvalidBallots() {
        let drafts = [draft(a), draft(b), draft(c)]
        var reviews = threeSeatReviews()
        reviews[0].payload.ranking = ["A", "A"]
        XCTAssertThrowsError(try TableGate.borda(seats: [a, b, c], drafts: drafts, reviews: reviews))
        reviews = threeSeatReviews(); reviews[1].payload.ranking = ["A", "C"]
        XCTAssertThrowsError(try TableGate.borda(seats: [a, b, c], drafts: drafts, reviews: reviews))
        XCTAssertThrowsError(try TableGate.borda(seats: [a, b, c], drafts: drafts, reviews: Array(threeSeatReviews().dropLast())))
        XCTAssertThrowsError(try TableGate.borda(seats: [a, b], drafts: [draft(a), draft(b)], reviews: [review(a, sees: [b], rank: [0]), review(b, sees: [a], rank: [0])]),
                             "two-seat tables skip Borda")
    }

    // MARK: Central claims

    func testCentralClaimsMarkedEscalatedAndAnswerFallback() {
        let marked = draft(a, claims: [DraftClaim(text: "one"), DraftClaim(text: "two", central: true)])
        let drafts = [marked, draft(b)]
        XCTAssertEqual(TableGate.centralClaims(draft: marked, drafts: drafts, reviews: []), [2])
        let escalate = [review(b, sees: [a], rank: [0], objections: [objection("A.1", .factual, .high)])]
        XCTAssertEqual(TableGate.centralClaims(draft: marked, drafts: drafts, reviews: escalate), [1, 2])
        let medium = [review(b, sees: [a], rank: [0], objections: [objection("A.1", .factual, .medium)])]
        XCTAssertEqual(TableGate.centralClaims(draft: marked, drafts: drafts, reviews: medium), [2])
        let none = draft(c, claims: [DraftClaim(text: "x"), DraftClaim(text: "y")])
        XCTAssertEqual(TableGate.centralClaims(draft: none, drafts: [none], reviews: []), [0], "falls back to the answer")
    }

    // MARK: Gate

    private func gate(_ drafts: [SeatDraft], _ reviews: [SeatReview]) -> GateDecision {
        TableGate.gate(seats: [a, b, c], drafts: drafts, reviews: reviews, order: [a.id, b.id, c.id])
    }
    private var plain: [SeatDraft] { [draft(a), draft(b), draft(c)] }

    func testGateClosedWhenNothingTriggers() {
        let decision = gate(plain, threeSeatReviews())
        XCTAssertFalse(decision.open); XCTAssertTrue(decision.contested.isEmpty); XCTAssertTrue(decision.reasons.isEmpty)
    }

    func testRuleAOpensAloneOnTopTwoObjection() {
        // b (second) objects to a's central claim at medium severity; not high, so rule b stays quiet.
        let decision = gate(plain, threeSeatReviews(extra: [b.id: [objection("A.1", .tradeoff, .medium)]]))
        XCTAssertTrue(decision.open)
        XCTAssertEqual(decision.contested.map(\.rule), ["a"])
        XCTAssertEqual(decision.contested.first?.author, a.id)
        XCTAssertEqual(decision.contested.first?.objector, b.id)
    }

    func testRuleAOpensAloneOnReviewerConflict() {
        let conflict = ReviewConflict(a: "A.1", b: "B.1", note: "they disagree")
        let decision = gate(plain, threeSeatReviews(conflicts: [c.id: [conflict]]))
        XCTAssertTrue(decision.open)
        XCTAssertEqual(Set(decision.contested.map(\.rule)), ["a"])
        XCTAssertEqual(Set(decision.contested.map(\.author)), [a.id, b.id])
    }

    func testRuleAIgnoresPreferenceLowSeverityAndNonCentralClaims() {
        XCTAssertFalse(gate(plain, threeSeatReviews(extra: [b.id: [objection("A.1", .preference, .high)]])).open)
        XCTAssertFalse(gate(plain, threeSeatReviews(extra: [b.id: [objection("A.1", .factual, .low)]])).open)
        let noncentral = [draft(a, claims: [DraftClaim(text: "minor"), DraftClaim(text: "major", central: true)]), draft(b), draft(c)]
        XCTAssertFalse(gate(noncentral, threeSeatReviews(extra: [b.id: [objection("A.1", .factual, .medium)]])).open)
        XCTAssertFalse(gate(plain, threeSeatReviews(extra: [b.id: [objection("A.9", .factual, .high)]])).open, "unresolved refs are ignored")
    }

    func testRuleBOpensAloneOnHighObjectionToSpineFromOutsideTopTwo() {
        let decision = gate(plain, threeSeatReviews(extra: [c.id: [objection("A.1", .safety, .high)]]))
        XCTAssertTrue(decision.open)
        XCTAssertEqual(decision.contested.map(\.rule), ["b"])
        // a sees [b, c], so "A.1" is b's claim: a high objection to a non-spine draft does not trigger rule b.
        let nonSpine = gate(plain, threeSeatReviews(extra: [a.id: [objection("A.1", .safety, .high)]]))
        XCTAssertFalse(nonSpine.contested.contains { $0.rule == "b" }, "rule b is about the spine only on multi-seat tables")
    }

    func testRuleCOpensAloneOnSourcedMinorityClaim() {
        let source = [TableSource(url: "https://example.org/x", quote: "q")]
        let sourcedMinority = draft(c, claims: [DraftClaim(text: "sourced", central: true, topic: "t2", sources: source)])
        let decision = gate([draft(a), draft(b), sourcedMinority], threeSeatReviews())
        XCTAssertTrue(decision.open)
        XCTAssertEqual(decision.contested.map(\.rule), ["c"])
        XCTAssertEqual(decision.contested.first?.author, c.id)
        // The spine has its own sourced claim on topic t2: nothing to add.
        let spineSourced = draft(a, claims: [DraftClaim(text: "spine sourced", central: true, topic: "t2", sources: source)])
        XCTAssertFalse(gate([spineSourced, draft(b), sourcedMinority], threeSeatReviews()).open)
        // Null topics never trigger; unsourced claims never trigger.
        let noTopic = draft(c, claims: [DraftClaim(text: "s", central: true, topic: nil, sources: source)])
        XCTAssertFalse(gate([draft(a), draft(b), noTopic], threeSeatReviews()).open)
        let unsourced = draft(c, claims: [DraftClaim(text: "s", central: true, topic: "t2")])
        XCTAssertFalse(gate([draft(a), draft(b), unsourced], threeSeatReviews()).open)
    }

    func testNoCentralClaimFallsBackToAnswersForTheGate() {
        let bare = [draft(a, claims: []), draft(b, claims: []), draft(c, claims: [])]
        XCTAssertFalse(gate(bare, threeSeatReviews()).open)
        let conflict = ReviewConflict(a: "A.0", b: "B.0", note: "main answers differ")
        let decision = gate(bare, threeSeatReviews(conflicts: [c.id: [conflict]]))
        XCTAssertTrue(decision.open)
        XCTAssertEqual(Set(decision.contested.map(\.key.index)), [0])
    }

    func testTwoSeatGateOnlyRecords() {
        let drafts = [draft(a), draft(b)]
        let reviews = [review(a, sees: [b], rank: [0], objections: [objection("A.1", .factual, .high)]), review(b, sees: [a], rank: [0])]
        // Labels: a saw b as "A", so "A.1" is b's claim.
        let decision = TableGate.gate(seats: [a, b], drafts: drafts, reviews: reviews, order: [a.id, b.id])
        XCTAssertTrue(decision.open)
        XCTAssertEqual(Set(decision.contested.map(\.rule)), ["a", "b"])
        XCTAssertEqual(decision.contested.first?.author, b.id)
        let source = [TableSource(url: "https://example.org/y")]
        let sourced = [draft(a, claims: [DraftClaim(text: "s", central: true, topic: "t1", sources: source)]), draft(b)]
        let calm = [review(a, sees: [b], rank: [0]), review(b, sees: [a], rank: [0])]
        let symmetric = TableGate.gate(seats: [a, b], drafts: sourced, reviews: calm, order: [b.id, a.id])
        XCTAssertEqual(symmetric.contested.map(\.rule), ["c"], "rule c runs in both directions on two-seat tables")
        XCTAssertEqual(symmetric.contested.first?.author, a.id)
    }

    // MARK: Role choices

    func testGavelChoice() {
        var setup = TableFix.balanced()
        // Spine a (anthropic): strongest drafter of another family is b (57) over c (46).
        XCTAssertEqual(TableGate.gavel(setup: setup, spine: TableFix.opus.id).seat, TableFix.sol.id)
        setup.gavel = TableFix.kimi.id
        XCTAssertEqual(TableGate.gavel(setup: setup, spine: TableFix.opus.id).seat, TableFix.kimi.id)
        let fallback = TableGate.gavel(setup: setup, spine: TableFix.kimi.id)
        XCTAssertEqual(fallback.seat, TableFix.opus.id)
        XCTAssertNotNil(fallback.note, "a gavel that is the spine author falls back and records it")
        setup.allowSameFamily = true
        setup.drafters = [TableFix.opus, TableFix.seat(.claude, "claude-sonnet-5-5", 7)]
        setup.gavel = nil
        XCTAssertNil(TableGate.gavel(setup: setup, spine: TableFix.opus.id).seat, "no seat from another family")
    }

    func testEditorChoiceFamilyRuleAndFixedEditor() {
        let setup = TableFix.balanced()   // pool: fable (anthropic), astra (openai)
        XCTAssertEqual(TableGate.editor(setup: setup, spine: TableFix.opus)?.seat.id, TableFix.astra.id)
        XCTAssertEqual(TableGate.editor(setup: setup, spine: TableFix.sol)?.seat.id, TableFix.fable.id)
        XCTAssertEqual(TableGate.editor(setup: setup, spine: TableFix.kimi)?.seat.id, TableFix.fable.id)
        var anthropicOnly = setup; anthropicOnly.editorPool = [TableFix.fable]
        XCTAssertNil(TableGate.editor(setup: anthropicOnly, spine: TableFix.opus))
        anthropicOnly.allowSameFamily = true
        let same = TableGate.editor(setup: anthropicOnly, spine: TableFix.opus)
        XCTAssertEqual(same?.seat.id, TableFix.fable.id)
        XCTAssertEqual(same?.note, "same-family editor (owner allowed)")
        XCTAssertEqual(TableGate.editor(setup: TableFix.fast(), spine: nil)?.seat.id, TableFix.sonnet.id)
    }

    func testAuditorChoice() {
        var setup = TableFix.balanced()
        XCTAssertEqual(TableGate.auditor(setup: setup, editor: TableFix.astra)?.id, TableFix.hydrogen.id)
        XCTAssertNil(TableGate.auditor(setup: setup, editor: TableFix.carbon), "the only auditor shares the editor's family")
        setup.auditorPool = []
        XCTAssertNil(TableGate.auditor(setup: setup, editor: TableFix.astra))
    }
}
