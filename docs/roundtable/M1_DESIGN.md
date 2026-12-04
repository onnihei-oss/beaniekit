# Roundtable v2 — M1 design (protocol v2 inside the existing pipeline)

Lead's design for M1, written before any code. Source of truth for behaviour is
`PLAN_V3.md` ("How a run works"). This file fixes the types, the call sequence,
the gate rule and the storage migration so implementers can work from it.

## 1. Principle: Classic is untouched

- The current team pipeline (`TeamConfiguration`, `TeamRoundtableService`,
  `LivePlan`, `LiveRunResult`, `team_turn.py` request **version 1**) is "Classic".
  Its code paths, prompts, limits and validation do not change.
- v2 lives in new files and new types: `TableProtocol.swift` (types, prompts,
  schemas, parsing), `TableGate.swift` (Borda + gate, pure functions),
  `TableEngine.swift` (actor that runs stages), `TableCallClient.swift`
  (real provider calls). Nothing in Classic calls into them.
- Sessions gain two optional fields: `tableSetup: TableSetup?` and
  `tableRuns: [TableRun]?`. Both require **payload v8**. A session without them
  stays at payload v7 when saved, byte-identical in every other field.

## 2. Storage migration (payload v8)

- `RoundtableSession.validate()` accepts payload versions 1…8. `tableSetup` /
  `tableRuns` present ⇒ `payloadVersion >= 8`; `tableRuns.count <= 10`; each run
  validates.
- New `RoundtableSession.requiredPayloadVersion`: 8 if either v8 field is
  non-nil, else 7. Every place that currently assigns `payloadVersion = 7`
  (`RoundtableStore.swift:216`, `RoundtableLibrary.swift:200,223,266,307,349`)
  assigns `requiredPayloadVersion` instead. Result: Classic saves are exactly
  as before.
- SQLite `user_version` stays 7: no table changes. Payload cap stays 2 MB. A
  v8 payload in an older build is reported as "needs a newer BeanieKit" and
  kept (existing behaviour).
- **Tests first (step M1.1, before any store change):**
  1. Golden Classic fixture: with the *current* code, build a Classic team
     session (3 members, peer discussion on, one complete fixture run with
     fixed UUIDs/dates), save it through `RoundtableStore`, and commit two
     artefacts under `tests/BeanieKitCoreTests/Fixtures/`: the raw payload
     JSON exactly as stored, and the list of prompts a fake
     `TeamTurnExecuting` client received when `TeamRoundtableService` ran the
     reopened plan.
  2. Test `testClassicGoldenSessionReopensUnchanged`: write the golden payload
     into a fresh v7 DB with raw SQL, load, assert every field equals the
     decoded golden, save again, assert stored payload version is still 7 and
     the stored bytes decode to an equal session.
  3. Test `testClassicGoldenSessionRerunsIdentically`: reopen, build a
     `LivePlan`, run with the fake client, assert prompts == golden prompts.
  4. Test an old v1…v6 DB (`user_version` set to 5 with a payloadVersion 5
     session) opens and upgrades the version number only.
  These tests must pass on the unchanged code and keep passing after M1.

## 3. Types (`TableProtocol.swift`)

```swift
enum TableMode: String  { plan, review, brainstorm, research, decide }
enum TableTier: String  { fast, balanced, deep, private }
enum TableStage: String { charter, draft, review, gate, challenge, evidence, edit, audit, fix }
enum Effort: String     { low, medium, high }

struct TableSeat: Codable, Equatable, Identifiable {
  id: UUID; model: TeamModel; family: String   // "anthropic","openai","google","moonshot","qwen","deepseek","meta","local-qwen"...
  strength: Int                                // index floor used for "strongest" (static table in M1, registry in M2)
  lens: TableLens?                             // frozen copy: id, version, title, promptText (method/checks/output_adds/red_flags)
  perspective: String?                         // Brainstorm perspective sampling only
}
struct TableSetup: Codable, Equatable {
  version = 1; mode; tier; drafters: [TableSeat] (2…4, one per family unless allowSameFamily)
  editorPool: [TableSeat]      // ordered by preference; engine takes the first whose family != spine author family
  fixedEditor: Bool            // two-seat tables (Fast, Private): editor = editorPool[0], family rule waived, editor also picks the spine
  auditorPool: [TableSeat]     // first whose family != editor family; empty ⇒ code checks only
  gavel: UUID?                 // drafter holding challenge role; nil ⇒ auto (strongest drafter whose family != leading draft's)
  challengeRounds: Int (0…2); highStakes: Bool; allowSameFamily: Bool
  effort: drafts .medium, reviews .low, editor .high, audit .low  (per-role, stored)
  limits: TableLimits { maxCalls ≤ 24, perCallSeconds 30…600, totalSeconds ≤ 3600, tokenStop, maxCostUSD (M2) }
  static func tier(_:mode:catalog:) -> TableSetup   // presets from PLAN_V3 Tiers table; M1 ships Classic-provider presets, M2 adds OpenRouter/Fable
}
```

`TeamModel.validate()` is unchanged in M1 (Fable/OpenRouter arrive in M2).
`TableSetup.validate()` reuses `TeamModel.validate()` for every seat.

### Persisted run

```swift
struct TableRun: Codable {
  version = 1; runID; sessionID; question; setup: TableSetup; charter: TableCharter
  state: running | paused | complete | failed | cancelled | usageLimit
  calls: [TableCall]                    // one per provider call, incl. repairs
  drafts: [SeatDraft]                   // seat id + parsed DraftPayload
  reviews: [SeatReview]                 // reviewer id + label→seat map it saw + parsed ReviewPayload
  borda: [UUID: Int]?; spine: UUID?; gate: GateDecision?
  challenge: [ChallengeRound]; evidence: [EvidenceCheck]   // evidence filled in M2/M4; empty in M1
  editor: UUID?; editLabels: [String: UUID]; edit: EditPayload?; audit: AuditPayload?; fixApplied: Bool
  codeChecks: [String]; skipped: [StageSkip{stage, reason}]; document: String (rendered Markdown)
  error: String?; pause: TablePause? (M2)
}
struct TableCall: Codable { index; stage; seat: UUID; provider; requestedModel; reportedModel?; repair: Bool
  state: running|succeeded|failed; inputTokens?; outputTokens?; tokens?; costUSD?; seconds; error? }
```

Raw replies are not stored (only parsed payloads), to keep sessions under the 2 MB
payload cap. A reply that fails parsing twice is kept as the first 2 KB in
`TableCall.error` for diagnosis.

## 4. Call sequence (engine)

The engine is a stage machine over `TableRun`: each stage runs only if its output is
missing, so a stopped/paused run can resume without redoing finished stages.

| # | Stage | Calls | Rule |
|---|-------|-------|------|
| 0 | Charter | 0 | Code: goal = brief; constraints = brief lines starting `Constraint:`/`Must:`/`Don't`; rubric + central topics from a per-mode template (no utility model in M1). |
| 1 | Drafts | 1 per drafter | Parallel across providers; Ollama seats sequential (one large model at a time). Prompt: rules + charter + lens (+ perspective in Brainstorm) + draft schema. Target 600–1,200 words of content; outside 300–1,800 ⇒ warning, not failure. |
| 2 | Cross-review | 1 per drafter | Each reviewer sees every *other* draft, labelled A, B, C in a per-reviewer shuffled order (seeded from runID + reviewer id, so fixtures are deterministic). Never its own. Review schema, ≤ 300 words. |
| 3 | Gate | 0 | Code (§5). |
| 4 | Challenge | 0–(1 + authors) × rounds | Only if gate open and `challengeRounds > 0` (Balanced 1, Deep 2, Fast/Private 0 ⇒ skipped "tier has no challenge"). |
| 5 | Evidence | 0 | M1: skipped, reason "evidence check arrives in M2/M4". Claim marks are computed from support tags (§6). |
| 6 | Edit | 1 | Editor per pool rule. Spine + graft for plan/review/research/decide; fuse for brainstorm. Draft labels shuffled again for the editor. |
| 7 | Audit | 0–1 | Auditor per pool rule. Empty pool ⇒ "code checks only". Never skipped because drafts agreed. |
| 8 | Fix | 0–1 | Only if audit has any high/medium finding: editor revises once. Audit is not rerun. |

Two-seat tables: Borda is skipped (reason "two drafts; editor picks the spine"); the
fixed editor chooses the spine and reports it in `EditPayload.spine`.

Every call: compiled prompt ≤ 60,000 bytes; one **repair** attempt if the reply is
not valid JSON for the stage schema (repair prompt = original prompt + the parse
error + "return only the JSON object"), counted as its own `TableCall`. A failed
call stops the run with state `failed` and keeps everything finished (pause-and-ask
replaces this in M2). Before each call the engine checks `maxCalls`, `tokenStop`,
the session deadline and (M2) `maxCostUSD`; it stops *before* a call that would
pass a cap.

Expected calls: Balanced 3 drafts + 3 reviews + (gate open: 1 gavel + 1–2 author
replies) + edit + audit (+ fix) = 8–12. Fast = 2 + 2 + 1 = 5. Private = 5.
Deep = 4 + 4 + (0–6) + 1 + 1 (+1) = 10–17.

## 5. Borda and the gate (`TableGate.swift`, pure, fully unit-tested)

**Borda.** Each reviewer ranks the k = n−1 drafts it saw; position p (0-based) gets
k−1−p points. Every draft is ranked by the same n−1 reviewers, so totals compare
fairly. Ties: fewer high-severity non-preference objections, then higher author
strength, then seat order. Leading draft = spine (multi-seat tables).

**Central claim.** A claim is central if its author marked `central: true`, or any
reviewer filed a `high` objection against it. If no claim in a draft is central,
the draft's `answer` is treated as one central claim with id `answer`.

**Gate opens if any of:**
- (a) *Top-two disagreement*: the author of draft #1 objected (kind ≠ preference,
  severity ≥ medium) to a central claim of draft #2 or vice versa, **or** any
  reviewer listed a `conflict` between a central claim of #1 and a central claim
  of #2.
- (b) *Unanswered high objection*: any `high`, non-preference objection against a
  claim of the spine draft.
- (c) *Sourced minority*: a central claim in a non-spine draft has ≥ 1 source, and
  the spine has no sourced claim with the same normalised `topic`.

Output `GateDecision { open, reasons: [String], contested: [ContestedClaim] }` with
`ContestedClaim { author: UUID, claimID, text, objector: UUID?, objection, rule: a|b|c }`.
Two-seat tables: rule (a) uses the two drafts; rule (b) uses the editor-agnostic
"either draft"; the gate still only *records* (challengeRounds is 0) and contested
claims go to the editor as margin-note candidates.

**Gavel.** `setup.gavel` if set and valid, else the strongest drafter whose family
≠ the spine author's family. Contested claims authored by the gavel holder are not
debated; they go to the editor as "contested, not debated" margin-note candidates
(builder choice, logged).

**Challenge round r.** Call 1: gavel holder gets the contested claims (author
anonymised as a label) and returns `{challenges:[{ref, challenge, evidence?}]}`
(round 2: `{rulings:[{ref, press: Bool, challenge}]}`, only refs whose author
rebutted). Then one call per distinct author of challenged refs:
`{responses:[{ref, stance: concede|rebut|dissent, text, sources}]}`. Outcomes:
conceded ⇒ claim dropped or corrected; rebutted ⇒ stands, with evidence; dissent ⇒
mandatory margin note. Round 2 runs only in Deep, only for refs the gavel pressed.

## 6. Schemas (JSON, validated in Swift with bounds)

- **Draft**: `{answer, claims:[{id, text, central, topic?, sources:[{url, quote?}]}], alternatives:[], risks:[], openQuestions:[], ideas?:[{id, title, pitch}]}`
  (ideas required in Brainstorm). Bounds: ≤ 40 claims, strings ≤ 4 KB, total reply ≤ 40 KB.
- **Review**: `{ranking:[label], objections:[{draft, claim, kind: factual|feasibility|safety|tradeoff|preference, severity: high|medium|low, text}], conflicts:[{a:"A:c1", b:"B:c2", note}], padding:[{draft, note}], summary}`.
  Ranking must be a permutation of the labels shown.
- **Edit**: `{spine, title, answer, sections:[{heading, body}], claims:[{text, support:["A:c1"], sources:[{url, quote?}]}], risks, alternatives, marginNotes:[{claim, dissent, by, evidence?, ruling}], grafts:[{from:"B:c2", note}], ideas?:[{title, pitch, from:[]}], shortlist?:[], pick?:{title, reasons}}`.
- **Audit**: `{findings:[{kind: charter|contradiction|unsupported|constraint, severity, text, fix}]}`.

Claude: schema also passed with `--json-schema` (request field), output read from
`structured_output` if present; otherwise text is parsed. Codex and Ollama: schema
in the prompt + validation. All replies: strip ```json fences, take the outermost
`{…}` object, decode.

**Claim marks** (code, not model): claim with a source the evidence check verified ⇒
`verifiedSource`; sources present but check failed/not run ⇒ `notVerified`;
supported by ≥ 2 drafts' claims and no verified source ⇒ `agreedUnverified`;
otherwise `reasoned`.

**Code checks** (every tier, after edit/fix): JSON valid; answer non-empty; every
support/graft tag resolves to an existing draft claim; every challenge outcome of
`dissent` and every gavel-authored contested claim appears in `marginNotes`;
charter topics mentioned; length in range. Failures are listed in `codeChecks`
and in the receipt, not silently fixed.

## 7. Provider call path (`TableCallClient.swift` + `team_turn.py` request v2)

- New Swift protocol `TableCalling { func call(_ r: TableCallRequest) async throws -> TableCallReply }`;
  the engine only sees this, so fixtures replace it in tests.
- Real client (Claude/Codex): writes `request.json` (version **2**) with `O_EXCL`,
  hashes it, runs `team_turn.py --request … --approved-sha256 …` exactly like
  Classic. New v2 fields: `effort` (low/medium/high), `jsonSchema` (Claude only),
  `maxReplyBytes` (≤ 40,000), `timeout` (≤ 600). Version-1 requests keep every
  current bound and command byte-for-byte.
- `team_turn.py` v2: same `sandbox-exec` profile, auth check, clean environment,
  consumed marker, Claude `--safe-mode --restricted --setting-sources ""` with no
  tools. Only the `--effort` value, `--json-schema`, and Codex
  `-c model_reasoning_effort=` differ. Reply usage: input/output tokens separately
  when the provider reports them.
- Ollama: M1 calls the existing local path; larger context and prompt caps are an
  M2 item (M1 Private runs are fixture-only).
- OpenRouter (`api_turn.py`) and Fable arrive in M2 behind the same protocol.

## 8. Tests for M1 (fixture replies only, no live calls)

- Golden Classic tests (§2) — first.
- Borda: 3-seat and 4-seat ballots, ties, invalid ranking rejected.
- Gate: each of (a), (b), (c) opens it alone; none ⇒ closed; no-central fallback to `answer`.
- Engine with a scripted fake `TableCalling`: Balanced closed gate (7 calls,
  challenge skipped with reason), Balanced open gate (challenge round runs),
  Fast two-seat (no Borda, fixed editor picks spine), Brainstorm uses fuse
  prompt, invalid JSON ⇒ one repair then success, invalid twice ⇒ failed with
  drafts kept, audit finding ⇒ one fix pass, caps stop before the call, resume
  from a run with drafts already present makes no draft calls, reviewers never
  see their own draft, editor family ≠ spine family.
- Session v8 round trip; v8 field with payloadVersion 7 rejected.
- Python: `team_turn.py` v1 request command line unchanged (existing tests);
  v2 request builds `--effort medium --json-schema …` for Claude and
  `model_reasoning_effort` for Codex; bounds enforced.

## 9. Revisions after the pre-M1 design check (Fable, 22 Nov) — these override §1–§8

R1 **Prompt and size budget (blocker 1).** v2 requests (team_turn request v2) allow
prompts up to **120,000 bytes**. Parsed draft content is capped at **12,000 bytes**
(reply ≤ 16,000), reviews ≤ 4,000, challenge replies ≤ 4,000, edit ≤ 24,000, audit
≤ 4,000. The engine compiles a worst-case size estimate for the Edit prompt
(drafters × 12 KB + reviewers × 4 KB + challenge calls × 4 KB + charter) and
refuses the plan before call 1 if it exceeds 120,000. Drafts reach the editor and
reviewers as compact rendered text, not raw JSON.

R2 **Ephemeral `TablePlan` ticket (blocker 2).** Like `LivePlan`: frozen setup,
limits, question, worst-case call count, fresh UUID, never persisted. Every
execution (first run or resume) needs a new `TablePlan`; a resume counts the run's
prior `calls` against caps. A run loaded from disk in state `running` is shown as
`interrupted`. `TableCall.index` is monotonic across resumes; request folders are
`team-turns/<runID>-<index>` and never reused.

R3 **Storage: side table, not session payload (should-fix 3, 4, 10).** Table runs are
stored one row per run in a lazily created table
`roundtable_table_runs(run_id TEXT PRIMARY KEY, session_id TEXT NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)`
(same pattern as `roundtable_followups`), with `TableRun.version` inside the
payload, a 1 MB cap per row, and checkpoint saves after every stage. The saved
table setup for a session lives in `roundtable_table_setups(session_id TEXT PRIMARY KEY, payload BLOB NOT NULL)`.
`user_version` stays 7. The session payload changes **only** when a decision is
recorded on a table run: the session then carries `tableRunRefs: [TableRunRef{id, question}]`
and needs payload v8; `RoundtableDecision` validation resolves `sourceRunID` in
`liveRuns` or `tableRunRefs`. Limitation (logged): a pre-v2 build cannot list a
workspace whose sessions include a v8 session (its `list()` throws on the first
undecodable row). `document` is rendered from `edit` on demand, never stored.

R4 **Claude structured output (5).** M1 uses schema-in-prompt + validation for every
provider. `--json-schema` is probed with one pre-authorised live Claude call in M2
and enabled only if the envelope passes the existing one-turn checks.

R5 **Per-seat effort (6).** `TableSeat.effort: Effort?` overrides the role default.

R6 **Claim identity (7).** Code assigns claim keys after parsing: claim k of a draft is
shown to models as `<label>.<k>` (1-based), and stored as the canonical
`ClaimKey{seat: UUID, index: Int}` (index 0 = the draft's `answer`). Model-supplied
ids are ignored. Every call stores its label→seat map. Refs that don't resolve are
dropped and recorded in `codeChecks` ("unresolved ref B.7 from reviewer 2").

R7 **Topics (8).** The charter gives topic ids `t1…tn`. Draft claims carry
`topic: "t2"` or null; any other value becomes null. Rule (c) compares topic ids;
claims with null topic never trigger it. Two-seat tables evaluate (c) symmetrically
(either draft) and only record it.

R8 **Eligibility (9).** `TableSetup.validate()` checks, for every drafter as possible
spine, that `editorPool` has a seat of another family (skipped when `fixedEditor`
or `allowSameFamily`). With `allowSameFamily` the first pool seat is used and the
run records "same-family editor (owner allowed)". A user-set gavel that is the
spine author falls back to the auto rule (recorded). No eligible gavel ⇒ challenge
skipped, reason "no seat from another family to challenge". Auditor with no other
family ⇒ code checks only, recorded.

R9 **Tests (11).** Golden reopen compares JSON trees (golden raw JSON vs re-saved raw
JSON, ignoring only `revision` and `updatedAt`); the golden session gains `notes`,
`localReplies`, `localPlanningBrief` and `previewJSON` where constructible. A golden
v1 argv test pins `commands()` / team_turn v1 command lines (incl. `--safe-mode`,
`--restricted`, `--setting-sources ""`, `--max-turns 1`, `--effort low`, `--tools ""`)
**before** team_turn.py changes; v2 argv may differ only in the `--effort` value
and Codex `-c model_reasoning_effort=`. Pinned M1 call counts: Balanced (3 seats,
gate closed) = 3 + 3 + edit + audit = **8**; gate open with one challenged author
= **10**; Fast = 2 + 2 + edit = **5**. Added cases: oversize plan refused, resume
after a failed call, no eligible editor, parallel draft failure with siblings in
flight (siblings' finished drafts kept), row-size cap.

R10 **Seat validation (12).** Table seats have their own model allowlist
(`TableSeat.validate()`): `claude-{fable,opus,sonnet,haiku}-*`, `gpt-*` (Codex),
Ollama with weights metadata, and (M2) OpenRouter registry ids without `:free`.
`TeamModel.validate()` and Classic stay unchanged. `TableSeat` has its own
`TableProvider` enum (`claude, codex, ollama, openrouter`); it converts to
`TeamModel` only for the Classic-compatible call paths.

R11 **Typed errors and usage (13).** `TableCalling` throws `TableCallError{code, message, retryAfterSeconds?}`
where `code` reuses team_turn's `errorCode` values (`quotaOrBilling`, `timedOut`, …).
A reply without token usage stops the run with state `usageUnknown` (same rule as
Classic), keeping finished stages.

R12 **Ollama (14).** The real client refuses Ollama seats in M1 ("local table seats
arrive in M2"). Private-tier tests are fixture-only.

R13 **Borda ties (15).** `TableRun.tieBreak: String?` records how the spine was chosen
when Borda totals tie.
