# Changelog

## Full Project Launch Package v1.0 — 2026-10-23

- Preserved all v0.3 prototype code and 29 original tests, original Mac audit, 21 bundled skills and 99 catalog entries.
- Added authoritative master brief, architecture, feature-status, safety contract, Roundtable/website quality plans, roadmap and acceptance tests.
- Added three dedicated Council team presets: Game Studio, Audio Lab and Product Studio (alongside default and Web Studio).
- Added Mac-first Sprint 0 coding prompt and separate prompts for ChatGPT Work versus Claude/Codex running locally.
- Added `AGENTS.md`, `CLAUDE.md`, non-overwriting source location default, repository preflight, verification script, Git ignore and review template.
- Explicitly preserved **not tested on macOS** status. No third-party tool installation, server transfer or cleanup performed.

## Earlier starter history

- v0.3 — unified 99-entry integration catalog, 21 skills, original Mac audit and Toolbox.
- v0.2 — Web Studio and six website skills.
- v0.1 — SwiftUI shell, CLI Roundtable and Storage Guardian prototype.

## v1.1 — Sprint 0, 2026-10-23

- Native Mac build/launch and UI evidence; installed Xcode selected per process.
- Tested async process core, typed results, cancellation/deadline/output limits and descendant cleanup.
- Validated repo selection and repo-local settings persistence.
- Complete Roundtable phase/provider previews and truthful incomplete/partial fixture outcomes; live run disabled pending validation/approval.
- Descriptor-based selected-folder Guardian scan; no implicit roots, protected files and source trees excluded; every storage mutation/prune blocked.
- Toolbox native previews and Logic Creator Studio bundle detection; no installs.
- 51 Python tests, 17 Swift tests, independent safety review, screenshots/logs and updated source handoff.


## v1.1.1 — provider compatibility follow-up, 2026-10-23

- Existing Claude Max and ChatGPT logins each passed one bounded planning call; no API-key route or global preference change. Evidence includes runtime restrictions, versions, unknown-key diagnostics, token accounting and the restored cache timestamp.
- Located existing Claude Code in VS Code extension without reinstalling or changing PATH.
- Corrected Codex global approval-flag position; reject Claude JSON error results.
- 53 offline Python tests pass. Live full Roundtable and storage mutation gates stay disabled.


## v1.3 — bounded live Roundtable pilot, 2026-10-23

- Added native per-run review/one-use approval, selected existing CLI paths, adjustable call/time/token stopping, cancellation and saved provider replies.
- Added subscription-only isolated provider helper: independent Claude/Codex proposals, separate Codex critique and Claude brief; no API fallback, app retries or global settings writes.
- Migrated local session schema/payload to v2; never persist approval or credentials. Added partial-failure checkpoints and reserve result capacity before approval.
- Added 8 native tests and 18 Python fixture tests (including macOS sandbox boundary); totals 42 native and 71 Python. Runtime outcomes and UI limits are in `qa/LIVE_ROUNDTABLE_REPORT.md`.


## v1.3.1 — native approval/results screen acceptance, 2026-10-23

- Fixed decorative editor borders intercepting clicks; question and multiline notes now accept keyboard focus.
- Kept Cancel/Approve visible in a bounded scrolling review sheet; added explicit reply/limit visibility buttons and stable accessibility identifiers.
- Added reproducible zero-model Xcode screen tests with a disposable workspace, exact false-path assertions and a helper that refuses live executables. Added portable fixture-guard/path-escaping regressions.
- Current screen evidence and remaining limits: `qa/NATIVE_LIVE_UI_REPORT.md`. Production one-use approval and provider helper are unchanged.


## v1.4 — owner-confirmed decisions and Markdown export, 2026-10-23

- Native decision form, explicit local confirmation and append-only records with original question, optional saved run, rationale, dissent and next steps.
- Atomic decision/session save; revision conflict and failure leave the form unconfirmed. Twenty-record and existing encoded-size bounds.
- Exact reviewed Markdown snapshot, optional private notes and replies, standard local save/cancel, and literal text fencing. Export grants no live or execution approval.
- Schema/payload v3 preserves legacy data and prevents older apps silently discarding decisions.
- New offline core and Xcode screen tests; no new model calls. Fixed an empty-array issue in the build helper under the bundled macOS shell.


## v1.5 — saved side-by-side proposal comparison, 2026-10-23

- Native run picker and two independently scrolling proposal columns with exact saved text, original question and provenance/state metadata.
- Explicit partial, failed, missing and empty handling; critique/brief text is never substituted for an independent proposal.
- Read persisted snapshots without saving or replacing unsaved drafts. Viewing clears a pending live ticket and grants no execution or decision approval.
- Seven core and two native screen cases added using prior saved replies and labelled local long/partial fixtures; no new inference. Schema v3 unchanged.


## v1.6 — local AI readiness and bounded trial foundation, 2026-10-23

- Metadata-only native Ollama/LM Studio checks, installed/loaded state, Mac memory and explicit no-runtime/no-model/unknown states.
- Narrow Ollama trial with installed local weights, positive server local-only policy, model/digest rechecks, one-use approval, requested output/context limits, timeout/cancel and no tools/cloud fallback.
- Transient trial reply clearly separate from saved council history. Schema v3 unchanged; existing cloud model routing unchanged.
- Eleven core fixture cases and one native metadata case; no runtime/model install, benchmark, real inference or global changes. Reviewer findings on late policy recheck and malformed loaded metadata fixed.

## v1.6.1 — approved local Ollama installation and real native trial, 2026-10-24

- Official checksum-verified standalone Ollama plus working Qwen2.5:3b and earlier Qwen3:4b weights installed in the working workspace; models/runtime excluded from shared source. No autostart, system-wide CLI link, cloud login, API spending or existing global setting edits. Official first-start generated only a new local identity keypair.
- Manual per-process sandbox launcher disables cloud, denies non-loopback networking/global writes and isolates inherited environment; no HOME reassignment. Profile passed in memory; redirected runtime paths rejected.
- Separate explicitly approved native trial checks exact question/digest/limits, performs one approval click and captures temporary results/reopen. Ordinary fixture suite remains separate.
- Real testing found token-capped preparatory replies; retained fixed project context, concise output instructions and explicit incomplete-cap notice with regressions. Unsuccessful Qwen3-specific switches were removed; smaller non-thinking Qwen2.5:3b produced the final reply. See trial report for every attempt, actual final output and exact limits.

## v1.7 — reviewed local project briefs, 2026-10-24

- Added optional per-session project brief with explicit atomic save of the reviewed whole draft, conflict handling, copying and reopen. SQLite/payload v4 preserves older data and blocks older apps from erasing new fields.
- Brief inclusion defaults off on every local window opening; exact question/brief are frozen in one-use review and sent only on approval. Context/model/inclusion changes revoke pending approval. Briefs remain excluded from cloud requests and Markdown export.
- Added an explicitly chosen editable BeanieKit starter; it is labelled unverified and potentially stale. No source, notes or history are automatically imported.
- Local reply input provenance remains visible while the transient reply is open. Local reply history and mixed councils remain future work.
- Core and native fixture/metadata tests cover boundaries, privacy, stale saves, migration, editor controls, normal quit/reopen and cancelled exact approval. No real generation or model-quality improvement is claimed for this slice; see project-brief report.

## v1.8 — explicitly saved local replies, 2026-10-24

- Immutable local reply records retain actual question/brief, model/digest/size, requested limits, completion time, usage/elapsed and capped state. Receiving a reply does not autosave it.
- Save reply and session atomically saves the reviewed whole draft with bounded, deduplicated history and revision-conflict protection. Failed saves leave the temporary reply visible; saved records grant no permission to regenerate.
- Read-only Saved local replies… opens persisted records without saving current draft edits, with original inputs and honest unknown/incomplete states. Copying a session retains provenance. Cloud prompts, decisions, comparison and Markdown remain separate.
- Schema/payload v5 preserves v1–v4 rows and blocks older writers. Fixture/native tests cover saves, normal quit/reopen, bounds, privacy and approval separation. No new real generation, API spending, downloads or global changes.

## v1.9 — Auto team and Customize team, 2026-10-24

- Native 2–4 participant builder supports Codex, Claude and installed Ollama choices, including different requested models within one provider. Honest reuse when fewer models exist; no automatic download or provider fallback.
- Editable focuses/reviewer/summarizer, explicit whole-draft setup saving, exact one-use review and cancellation guards. Independent proposals precede critical review and decision brief; peer sharing is explicit.
- Concrete per-process cloud model selection reuses existing subscription/auth/environment/tool/global-write restrictions. Catalog entries remain unverified candidates; actual reported model can stay unknown. No API key/credit-only Claude family route.
- Schema/payload v6 retains legacy content and freezes team provenance. Terminal team replies save/reopen, integrate decision references/Markdown and first-two proposal comparison with honest custom labels.
- 100 native core and 83 Python tests pass. Native production/fixture results and initial test-selector failure are recorded in `qa/AUTO_TEAM_REPORT.md`. No new real inference, API spending, installs or checked global setting changes.

## v1.9.1 — real Codex Auto team acceptance, 2026-10-24

- First native Codex-only Auto team trial completed four requested Sol/Astra calls through existing ChatGPT login, with exact one-use approval, saved results and normal Quit/reopen. Backend model identity remains unknown when unreported.
- Clarified all team prompts that approval is never saved/restored after ambiguous live planning advice. Application approval/persistence gates remain unchanged; injected peer-advice regression verifies prompt construction, not model compliance.
- Added explicitly opted-in four-call trial harness, default fixture team-execution block and offline isolation/scope regressions. No new live run for the clarification, API route, settings edits or migration. 101 core and 86 Python pass; focused native outcomes in trial report.

## v1.9.2 — mixed Auto team acceptance and local role correction, 2026-10-24

- Native mixed trial uses existing Codex/Claude logins and installed local Qwen, one-use approval, explicit peer sharing and save/Quit/reopen. Original role-quality finding and fresh retest are recorded separately.
- Local adapter now receives typed proposal/critical-review/decision-brief instructions from the reviewed phase; standalone defaults to proposal. Limits/policy/identity/gates stay unchanged. New full adapter fixture regression covers roles and independence.
- Native approval displays local digest/size. Separate opt-in mixed harness and scope/isolation tests retain default fixture blocking. 102 core/88 Python pass; exact native outcomes in mixed report. No new API route/global settings or storage migration.
