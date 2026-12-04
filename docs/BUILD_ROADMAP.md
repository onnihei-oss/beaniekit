# Delivery roadmap and implementation slices

## Project Work result reviews — v1.44, 2026-10-27

A saved staged candidate in a named project's Work area now offers **Review result against acceptance checks…**. The owner sees the exact task outcome/acceptance criteria, candidate comparison and saved check/apply/rollback summaries, then records **Needs changes** or **Accepted by owner**, checks actually performed, a reason, remaining issues and a next step. Needs changes requires a next step. This is an owner-reported candidate checkpoint; neither a successful compiler nor this review marks the whole project complete or proves runtime behavior.

Reviews are immutable, project-scoped saved records with exact task/candidate/evidence identities. Cancel saves nothing. Changed criteria or later check/apply/rollback records leave earlier reviews historical. Opening review verifies the app-owned candidate, reads saved app records and does not inspect current project files. Accepted-save failures retain one frozen review for save-only retry, including a lost acknowledgement after later source changes; no model, compiler, source apply or run permission is created. Normal reopening restores evidence only. See `qa/WORK_RESULT_REVIEW_REPORT.md` for actual tests and remaining verification limits.

The next gaps remain a reviewed result-to-Roundtable/follow-up handoff, larger workers and project-specific runtime/browser/Godot/DAW verification. Third-party tool execution, local source generation and Guardian removal remain unavailable. No fresh live calls, API spending or global settings changes.

## Confirmed Roundtable decision → Work task — v1.43, 2026-10-27

A saved confirmed decision in a named project's Roundtable now offers **Create Work task…**. Review the complete selected decision/question/rationale/dissent and write the new task's title, outcome and acceptance checks. Saving creates one real task in the existing project-scoped Work store, then opens that exact task with old file selections and approvals cleared. No agent/model, project file read, build or apply starts. Private session notes, unrelated decisions and model replies stay out; the retained origin stays local and is not automatically included in later model requests.

The review preserves current Work drafts and refuses busy/dirty/stale source or destination state, wrong projects and oversized complete records. Failed accepted saves retain the exact task identity and frozen payload for save-only retry; uncertain successful commits reconcile without duplicates, even after the original source session changes. A committed task stays saved if history refresh fails or Stop invalidates navigation. Cancel before acceptance creates no task. Normal Quit/reopen retains criteria and full historical origin, with no restored review, source access or run approval.

Evidence and remaining limits: `qa/DECISION_WORK_REPORT.md`. This bridges planning into the already implemented project worker; it does not automatically decompose decisions, verify runtime behavior or mark tasks accepted. General result acceptance and reviewed result-to-Roundtable discussion remain useful follow-up work. No live inference, spending, global settings change, new tab/store or Guardian removal.

## Approved project apply, backups and rollback — v1.42, 2026-10-27

A saved staged multi-file Work candidate can now be applied to its selected project after a fresh exact-folder choice and separate one-use review. All selected inputs, candidate, task and destination identities are rechecked. Verified original copies and prepared replacements are sealed before any source change. Project-local backups and append-only recovery journals live in `.beaniekit-work/<action UUID>`; no earlier versions are removed. A separate fresh-folder review restores recorded originals and moves created files into retained rollback storage. Current-file and backup verification is available after reopening. Reopening grants no authority, resumes no action and does not automatically inspect the project folder.

This first slice supports local APFS, existing parent directories and owned single-link bounded UTF-8 files with supported mode/group/extended attributes. It refuses later edits, links, unknown destination occupants, protected/settings/app-bundle paths and unsupported ACL/flags. The bundle is not atomic: brief missing-path intervals and partial failure are possible; pause other editors. Recovery requires a fresh review, and conflicts require owner resolution. Same-volume backups are not independent redundancy. Generated-code Run, arbitrary commands, dependency installation and Guardian removal remain disabled.

Actual evidence and limitations: `qa/WORK_APPLY_REPORT.md`. No live model call, added API spending, global setting change or owner runtime migration. This section supersedes earlier source-apply-unavailable statements only for saved staged multi-file candidates under these restrictions.

## Project multi-file work and task-to-build evidence — v1.41, 2026-10-26

Work now saves/opens a project task, freezes its outcome and acceptance checks into one approved multi-file proposal, compares all original/candidate files, stages a non-overwriting isolated candidate after separate approval, and records separately approved local check evidence. Up to eight chosen/declared UTF-8 source files,16KB each/32KB combined input; model reply4000 bytes, candidate48KB. The worker edits only explicit file IDs with anchored edits or owner-declared new slots. Existing-login one-call provider arrangements remain; local source generation, arbitrary agent tools, repository scripts, source apply and generated-code Run are unavailable. Task revisions make older attempts historical. Existing one-file history remains accessible.

Toolbox now retains project-local behavior, plain-instruction skill snapshots and opt-in fixed local plugins. Add/inspect bundled skills, import/review a UTF-8 instruction file, or add the implementation starter pack. New multi-file implementation and build-evidence review skills bring the bundle to23 skills/101 catalog records. Four built-in adapters perform Swift library compilation, C++/header library compilation, HTML title/alt/local-reference checks and strict JSON parsing. These do not install third-party MCPs, execute skills or edit global provider settings. Dirty task/tool drafts block switching/Quit until saved or explicitly discarded; they survive navigation during this app session but are not durable until saved. Accepted failed results support save-only retry.

Exact evidence, failed attempts and limitations are recorded in `qa/MULTIFILE_WORK_REPORT.md`. Compiler success is selected-snapshot evidence, not runtime verification or owner acceptance. This checkpoint does not establish live multi-file model quality/authentication or unrestricted agents. No fresh live inference, API spending, purchases/downloads or global settings changes. Guardian remains removal-disabled. This section supersedes historical unfinished claims below only within its bounded scope.

## Saved-work source task handoff — 2026-10-26

Saved project work now prepares a source-specific task through exact replacement review into Agent Studio: current criteria and optional current owner feedback, privacy exclusions,2048-byte/control validation, immutable destination tokens and final source/workspace/cancellation checks. Success clears old file selection and approvals; fresh file/model review remains required. Unrun text is explicitly ephemeral across Quit; saved work persists. Focused Swift42, full offline Python240, actual native controller guards and Xcode39/48/56 plus final56 pass; the failed pointer-startup attempt and rejected geometry hypothesis remain explicit in `qa/WORK_SOURCE_HANDOFF_REPORT.md`. No live inference, API spending, global changes, source Run permission or Guardian expansion. Durable task/source/build linkage and broader workers remain unfinished.

## Butler attachment checkpoint — 2026-10-26

Butler renderer6 now uses the measured visible shoulder/elbow, a connected shorter forearm and a consistent new rest for entry/return; old1–5 rest/artwork/contracts remain retained. Body-only occlusion and corrected socket depth avoid the inspected lower-centre finger island. Shared app/Stage/new standalone behavior,650ms frozen withdrawals and exact hard motion gates are covered by49,088 current checks plus prior motion suites; focused Swift60, offline Python240, all six actual native source contracts,15 identical historical4/5 exports and Xcode29/30/34/38/44/55 pass with separately repeated final-depth44/55. Source scopes, actual pixel joins, failed trials and limits are in `qa/BUTLER_ATTACHMENT_REPORT.md`. Outward/mechanical acting, small-size digits, greeting steps, displayed pacing and owner acceptance remain unfinished. No live inference, API spending, global changes, source-runtime permission or Guardian expansion.

## Butler beard-contact follow-up — 2026-10-26

Butler now uses renderer5 for higher outer-beard contact, articulated unequal fingers, a relaxed hand and settled wrist motion, shared by app/Stage/new standalone previews. Exact historical1–4 contracts/artwork remain retained; seven historical4 exports are byte-identical and original retained4 files/hashes revalidate. A fresh old-preview native reopen remains unverified after Xcode stalled. Current motion19,087 +legacy25,231/renderer4 6,696, focused Swift48, offline Python238, five actual fixed-source compiles and native Stage29/30/34 plus actual approval/build/save/Quitreopen44 pass with the scopes and failed attempts in `qa/BUTLER_CONTACT_REPORT.md`. This is a bounded acting improvement: small-size fingers merge, the arm remains mechanically stiff and inherited bottom cropping/owner visual acceptance remain open. No live inference, API spending, global changes, source-runtime permission or Guardian expansion.

## Native screen navigation follow-up — 2026-10-26

BeanieKit now has a pixel screen finder from its retro PC title control or Command-K, with names/synonyms, keyboard/pointer navigation, current-route title and all nine Workspace menu routes. Existing shortcuts, cached Roundtable drafts, approval sheets and source Stop are retained. Focused Core34 and final fixed-client Xcode00/02/49/53/54 pass, including open/closed title-header layout, compact/wide, Settings and normal Quit/reopen. Actual evidence and limits: `qa/WORKSHOP_NAVIGATION_REPORT.md`. Separate development preview only; no live inference, API spending, global changes or Guardian expansion. Projects page-local text, broader accessibility/multiwindow verification, Butler acting and general workers remain unfinished.

## Trusted preview viewport follow-up — 2026-10-26

The trusted source-preview harness now keeps an 800 × 560 content viewport and permits grow/shrink without losing View state. Actual fixed-counter Xcode input/resize/close, real compile/save/reopen provenance,10 monitor guards and 15 restrictive fixtures pass. The restrictive counter still fails AX, so generated-source Run remains unavailable. Source-only follow-up; no new main-app binary/install or live provider call. Evidence: `qa/SOURCE_PREVIEW_VIEWPORT_REPORT.md`.

## Reviewed standalone source compilation — v1.39, 2026-10-26

Agent Studio can now separately review and compile a saved standalone SwiftUI candidate using installed Xcode. The fixed compiler and local signer run under deny-default filesystem/process profiles with an absolute deadline, bounded diagnostics and monitored resources. Candidate, trusted harness, source hashes and output scope are shown before one-use approval. Builds retain immutable source provenance and hash receipts, with interrupted/failure history, persistence-only retry and no restored approval on reopen. A private per-attempt ASCII temporary folder works around an observed installed compiler crash with Unicode TMPDIR. Compilation does not launch, apply or install generated code. Runtime preview stays unavailable until its separate execution boundary is verified. Core8 and Python12 focused cases pass, including actual Unicode compilation/signature checks and outside-file/child cleanup negatives. Selected Swift304 (one documented unrelated Guardian timing exclusion), full Python236, actual native controller guards and Xcode51/52 approval/save/Quit/reopen tests pass. See `qa/SOURCE_COMPILATION_REPORT.md` for final evidence. Existing appearance renderer/artwork, providers, account arrangements and removal-disabled Guardian are preserved. No live inference, API spending or global settings change. General runtime preview, multi-file implementation, streaming/steering and broader Butler acting remain unfinished.

## Reviewed source patch worker — v1.38, 2026-10-25

Agent Studio now proposes actual code edits from one explicitly selected UTF-8 source file up to16KB. Exact full-source/model/executable review authorizes one bounded existing-login call; strict JSON, base SHA-256 and unique non-overlapping original-byte anchors produce a real candidate and diff. A second explicit diff review saves a non-overwriting isolated base/candidate/patch/manifest, never the original. History is versioned and bounded; reopening restores evidence only and requires selecting the original again before a new save review. Toolbar/menu Stop remains available after navigation; unsaved result checkpoints block Quit and support save-only retry. Tests use fixed clients and generated samples. Actual evidence and limitations: `qa/SOURCE_PATCH_WORKER_REPORT.md`. Arbitrary generated-code compilation/run/apply, multi-file execution, general local code generation and owner visual acceptance remain unfinished. No new live inference, API spending, global settings changes or Guardian work.

## Reviewed source context — v1.37, 2026-10-25

Saved project work now offers an explicit text-file selection and inclusive line-range review before creating a separate Roundtable. Exact UTF-8 bytes, whole-file/excerpt hashes and saved work criteria become a bounded historical origin; automatic file-path metadata/private commentary stay out. Selected text remains verbatim. Changed source/work/draft, oversized/model-ineligible context or failed atomic persistence creates no child. Reopening reads only retained origin/session data, with no restored model approval. This is source-grounded planning input, not repository understanding or verified claims. See `qa/PROJECT_SOURCE_CONTEXT_REPORT.md` for actual tests/builds and unverified behavior. General source-writing workers, source claim verification, broad integrations and completed fresh live discussion remain open. No live inference, API spending, global changes or Guardian work.

## Articulated scratch continuation — v1.36, 2026-10-25

Current native Butler uses a continuous articulated scratch arm over the unchanged resting portrait: fuller segmented hand, substantial brass cuff and elbow bearing, earlier forearm entry and eased return. Ordinary status changes retain the exact current arm phase; motion-off/reduced-motion/inactive gates reset immediately. Character Stage uses the same continuous controller. Exact renderer4 source/flag contracts preserve historical1/2/3 preview selection and retained renderer3 owner builds. This is a bounded animation improvement, not owner acceptance or completed character acting. Actual tests, failed checks and remaining limits are recorded in `qa/BUTLER_ARM_REPORT.md`. The previously approved real discussion stopped at Claude HTTP401; no live run, retry, login/global change, API spending or Guardian removal occurs in this slice.

## Owner-edited native preview checkpoint — v1.35, 2026-10-25

Saved local variants now have a distinct owner-authored patch/build path: exact declarative review before staging, separate actual-patch review before fixed-source compilation, retained outcomes and strict file/provenance checks before opening the selected standalone app. New attempt UUIDs never overwrite earlier work; history is bounded, approvals remain ephemeral and persistence-only retry protects unsaved results. Actual tests/builds, failed checks and remaining work: `qa/LOCAL_VARIANT_BUILD_REPORT.md`. No model call, invented usage, source apply, installation, global setting change or Guardian removal. General code workers, expanded acting and the real mixed discussion remain unfinished.

## Local appearance lab checkpoint — v1.34, 2026-10-25

Owner-edited style variants compare against the frozen original in the current renderer and save as separate immutable local records. Exact source matching, format/size/history bounds, accepted-save lifecycle ownership, fixed retry identity and explicit unsaved discard preserve original jobs and permissions. No model/backend/artifact action occurs. Core/native evidence and failed checks are recorded in `qa/LOCAL_APPEARANCE_VARIANTS_REPORT.md`; compiled variant builds and general source-writing workers remain future work. A fresh exact-approved real discussion produced HTTP401 from the first Claude model request after its login check passed; stopped1/8,zero replies,unknown usage,no Codex/local inference or retry. No login/settings repair or Guardian removal.

## Work-to-appearance checkpoint — v1.32, 2026-10-25

Saved work criteria and an explicitly selected current owner review can be copied through an exact replacement preview into the existing appearance worker. Privacy exclusions, UTF-8 bounds, stale-source/destination and final-return cancellation guards retain both drafts on failure. No model/build starts or approval transfer; copied text is a historical snapshot, not rechecked artifact evidence or a continuing link. An unrun worker draft remains ephemeral. Actual core/native evidence: `qa/WORK_APPEARANCE_HANDOFF_REPORT.md`. The worker still supports appearance settings only; general implementation, new acting and a completed real mixed discussion remain unfinished. No provider inference, API spending, global changes or Guardian removal.

## Greeting continuity checkpoint — v1.31, 2026-10-25

Only four inspected middle-row greeting poses are selected, with common registration, an ordered centre-return wrist cycle and an explicit atlas gutter. Historical renderer1/2 jobs retain exact artwork scopes; current renderer3 includes the new PNG and fixed compiler flag. All three compile. Source/core/helper/native evidence and rejected generated candidates are recorded in `qa/BUTLER_GREETING_REPORT.md`. Owner visual acceptance, broader acting and displayed frame pacing remain open. The last real mixed discussion still failed at its first Claude request; no retry or provider inference was performed for this slice. Existing approvals, settings and removal-disabled Guardian policy remain unchanged.

## Deadline checkpoint — v1.29, 2026-10-25

Shared boot-continuous deadlines prevent helper/task startup renewal and count authentication/local metadata against the approved allowance. Late valid evidence retains known usage but cannot permit another inference, worker staging, build receipt or completed session. Native normal/late fixture results and normal Quit/reopen pass; both preview compiler contracts pass. Swift238 pass with the unrelated900-second Guardian test explicitly excluded; Python208 pass/no skips. Actual system sleep and that timing anomaly remain unverified. See `qa/EXECUTION_DEADLINES_REPORT.md`. No live models/API spending/global changes; Guardian remains deferred and removal disabled. Next return to the freshly approved real mixed UI discussion and character-quality work.

## Reviewed follow-up checkpoint — v1.28, 2026-10-25

A saved owner decision can now lead to a separate reviewed next-question session with complete dissent and frozen provenance, without private notes/replies or inherited approval. Source revision/setup recheck, child and lineage insertion are atomic; failed reviews require explicit reload. Full Swift228 and10 focused follow-up cases pass. Native test35 passes normal Quit/reopen; test34 passes local status-transition/rest checks. Mac availability is now confirmed and automation starts. Earlier blocked native tests26/33 also pass: selected decision memory, actual isolated preview compilation, scope-bound review and normal Quit/reopen. Earlier dated evidence below retains its original scope; actual current results are in `qa/ROUNDTABLE_FOLLOWUP_REPORT.md`. The900.993-second existing timeout test is a timing concern, not deadline proof. Fresh real mixed discussion, broader acting/owner visual acceptance, source verification and general agent execution remain open. No model calls/API spending/global changes; Guardian remains deferred with removal disabled.

## Animation continuity checkpoint — 2026-10-25

Version1.27 adds one shared presentation controller with a bounded return from the current hand pose, hard reset/event consumption, centered eye-glance sequence and local simulated Working → success stage review. No new artwork, provider permission, execution capability or schema change. Shared24,751 checks, fullSwift218, Python195 (one existing skip), actual legacy/animated standalone builds and offscreen rendering pass. New native test34 compiles; runtime/lifecycle/24fps quality and owner acceptance remain open while Mac availability is unanswered. See `qa/BUTLER_TRANSITIONS_REPORT.md`. Guardian remains deferred and removal disabled; no live inference/API spending/global edit.

## Reliability checkpoint — 2026-10-25

Version 1.26 adds typed, sanitized subscription failure summaries with conservative classification and native saved-error formatting. Full Swift218 and Python195 (one existing skip) pass; affected tests pass after review wording correction. No new live model call or UI automation. Offline help does not validate the complete command or account/model access; historical Claude rejection remains unexplained. The pending native automation-startup gate and fresh mixed discussion remain open. See `qa/PROVIDER_DIAGNOSTICS_REPORT.md`. Provider arrangements, one-use approvals, no API spending/global changes and Guardian removal-disabled policy remain unchanged.

## Owner continuation — 2026-10-25

Remove built-in Finnish help; give every selected AI a bounded peer response turn after independent proposals, with reviewed sharing/call counts and preserved dissent. Refine the existing native pixel shell and Butler rig rather than restarting. The v1.20 slice uses 6/8/10 calls for 2/3/4 participants, keeps older saved sequences explicit, and preserves token/time/local context/output stopping. Gesture easing and native visual acceptance are recorded in `qa/PEER_DISCUSSION_REPORT.md`. Further owner-led art/animation refinement and a separately approved real discussion-quality trial remain useful next steps. No new API or settings changes.

## Current owner priority — 2026-10-24

Pause further Guardian expansion at the v1.14 checkpoint. The v1.15 workbench is preserved; v1.16 now adds a constrained UI + Butler implementation worker with an isolated one-file appearance patch, separate approved native build, saved evidence and actual compiled-preview tests. One real Codex subscription trial passed. Owner feedback requested more retro tech typography and UI/Butler motion; v1.17 implements that shared visual pass. v1.18 now adds native facial layers, blinking and bounded Wave/Nod gestures, with an original pixel display font and more playful shared chrome. Next refinements should follow visual feedback on the running app. Applying/installing a candidate remains a distinct future action; no automatic replacement. Reuse the existing providers and approval boundaries, with no new paid image API or global changes.

## Outcome-led priorities

**P0: runnable native foundation + source-of-truth** (first real sprint)
- Mac workstation audit and dependency/CLI compatibility report (without changes).
- Baseline Python tests; compile and run SwiftUI app on the owner's Mac (or record blocker in a cloud-only environment).
- Fix discovered failures, avoid hardcoded repo path and add typed process result/error/cancellation where necessary.
- Remove misleading GUI claims; make project selection and stored preferences reliable.
- Verify Roundtable *preview* and Guardian *scan* through GUI; no provider spending and no deletions.
- Produce `qa/SPRINT_0_REPORT.md` with tested commands, screenshots and exact limitations.

**P1: interactive Roundtable MVP**
- SQLite versioned sessions, session event model, streamed independent role turns, partial failures and cancel.
- UI: individual proposals, side-by-side comparison, dissent, challenge round and synthesis; user can add direction mid-session.
- Role/project presets: default, Web Studio, Audio Lab, Godot/Game Studio, Product Studio.
- Evidence state: verified URL/source vs unverified claim. User approval before creating plans/tasks.
- Hard per-session call-count and cost budgets, clearer session preview; provider authentication readiness and exact CLI flags tested.
- Definition of done: authenticated mixed-provider session on Mac, unexpected failure surfaced, saved/reopenable and exportable, no fabricated sources.

**P2: Projects, Agent Studio and Toolbox**
- Add/project select with user-approved folders, skills, recipes, decisions and repo references.
- Integrate Claude/Codex scoped sessions with viewable diffs, review agent and task status. Real Git worktrees where overlapping writers exist.
- Tool presence vs health vs authorization states. Per-project MCP permission profiles. Start with necessary Context7/Serena/Godot, then Blender, Xcode, browser.
- Keep external plugins optional and reviewed, never bulk auto-install.
- Definition: one a game prototype task and one Publish Mode review produce evidence; no unapproved repo writes.

**P3: Storage Guardian production *safe preview* and server test**
- Native disk scan, categories, protection/exception settings, durable audit UI.
- Configure local directories using secure user folder selection, server via explicit owner input, Rclone remote and Restic repository separately.
- Test fixture: archive to backup server, remote SHA-256 readback, restore sample, compare bytes; abrupt network failure/collisions/symlinks protected.
- Safe scheduled scans/notifications can follow. **No unattended deletion in P3**.
- Definition: inspector shows precise reclaimable vs proposed vs remote-verified bytes and protects all unknown/user content.

**P4: Web Studio quality loop**
- Site selection + build/test recipes, browser screenshot capture at 390/768/1440 px (adjust to actual project).
- Compare design concepts, actual visual screenshots, keyboard checks, axe reports, Lighthouse budgets, broken links, SEO metadata.
- Integrate approved frontend-design and Codex web tools; reject template-like aesthetics and invented product features.
- Definition: Publish Mode staging site tested in a real browser; preview only until owner approves deployment.

**P5: local AI, media workflows, release prep**
- Ollama/MLX realistic memory/performance benchmarks and model usage routing.
- Godot/Blender editor MCP and capture tests; JUCE pluginval/auval, host test evidence and DSP ML evaluation.
- Mac menu bar / background monitor only after hardened permissions and logs.
- Code signing/notarization/distribution only with explicit authorization.

## Sprint 0 — specific issue-level task list

| ID | Work | Acceptance test | Notes |
|---|---|---|---|
| S0-01 | Read repo and baseline status | Baseline test/log written; gaps listed | read-only |
| S0-02 | Read-only Mac audit | redacted report and tool readiness grid | no installation |
| S0-03 | Swift app build/launch | Xcode or `swift build` + screenshot on actual Mac | blocked if no Mac |
| S0-04 | GUI script bridge stabilization | valid results, nonzero failures, cancel/timeout tests | avoid deadlocks |
| S0-05 | Settings and repo detection | arbitrary stable repo location works | no hardcoded version path |
| S0-06 | Roundtable preview UI | role/mode summary matches CLI, no calls or spend | test isolation |
| S0-07 | Guardian read-only demo | disk scan correct, no file writes beyond `init` | temp fixtures |
| S0-08 | Test/doc/evidence report | all known limitations and follow-up tasks documented | human approval gate |

**First sprint deliverable:** a running native shell, a verified diagnostic audit, safe preview workflows and an honest technical report. Do **not** implement production delete, web deployment or auto-installation just to make progress appear faster.

## Coordination rules

- For large feature work: 1 architect proposes, 1 implementer builds in an isolated worktree, 1 reviewer tests independently.
- Small tasks: one agent with tests is faster and cheaper. More agents must demonstrate value.
- Multi-provider delegation may cost money and require authenticated local installations. Budget/permission check occurs before running.
- Store accepted decisions in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`; update status and relevant tests after every milestone.
- If cloud environment has no macOS: do meaningful code/docs/test work there, but explicitly leave the Mac build gate for user's machine.

## Sprint 0 observed progress — 2026-10-23

S0-01 through S0-08 have implementation/test evidence in `qa/SPRINT_0_REPORT.md`: baseline 33 Python tests; final 51 Python +17 Swift tests; native Mac build/launch; configured/renamed root; Quick/Deep previews; temporary Guardian scan/rejection; native cancel fixture; independent code review. Owner acceptance is pending. Live providers, production storage actions, persistence and browser QA remain outside this milestone. The next bounded work is provider path/adapter/budget validation after owner approval, then P1 session persistence/events.


## P1 local-session slice — 2026-10-23

Owner authorized native save/reopen using local storage, tests and continued approval gating. Implemented workspace-local SQLite schema v1 and typed payload v1 for drafts, user notes and optional roster snapshots. Save/update/copy/list/reopen are covered by native tests, including reopening through a fresh store/controller and conflicting updates. This completes the draft persistence portion only: streamed role events, genuine provider reply history, export and the complete P1 acceptance gate remain future work. No further inference was authorized or performed. See `qa/ROUNDTABLE_SESSIONS_REPORT.md` for exact evidence and the remaining manual UI check.


## P1 draft lifecycle acceptance follow-up — 2026-10-23

Native draft save → quit → reopen is now verified, including an updated saved record. Fixed the history Open accessibility control. This closes the draft lifecycle check from the previous slice; broader P1 live orchestration, event streaming, approval/usage controls and export remain open. Current evidence: `qa/NATIVE_REOPEN_REPORT.md`.


## P1 bounded live pilot — v1.3, 2026-10-23

Native per-session approval, binary selection, call/time/token stopping, subscription-only routing, independent proposals, critique, decision brief, cancellation and durable live reply history are implemented. Actual runtime evidence and native UI acceptance limits are in `qa/LIVE_ROUNDTABLE_REPORT.md`. Offline previews and the general legacy CLI run remain separate.

P1 is still incomplete: finish native approval/results UI acceptance, then structured decision checkpoints and a reviewed Markdown export. Follow with event streaming, source verification, comparison/branching and mid-session steering. Hard dollar budgets cannot be inferred from subscription token accounting. Project-writing execution, worktrees and diff approvals remain P2 with their own scope boundaries.


## P1 native live-screen follow-up — v1.3.1, 2026-10-23

The approval/results interaction gap is closed with five zero-model Xcode UI tests against the production binary and disposable fixtures: editing, long-question review, Cancel/Escape, saved failures/replies, cancellation and normal Quit/reopen. Fixed editor overlays intercepting clicks and bounded the review sheet. The desktop automation service remains unreliable; the owner approved Xcode as the alternative. Next bounded product slice is structured decision confirmation and Markdown export. Evidence: `qa/NATIVE_LIVE_UI_REPORT.md`.


## P1 owner-confirmed decisions and export — v1.4, 2026-10-23

Owner authorized native decision capture, Markdown export, tests and continued live approval gating, without API spending or global changes. Structured append-only decisions preserve choice, rationale, dissent/open questions, planning next steps, original question and optional saved-run reference. Confirmation saves the reviewed session and decision together; failures confirm nothing. Reviewed Markdown export includes explicit notes/reply choices and a user-selected file destination. Schema v3 migrates legacy sessions and blocks old-app downgrade. This completes the bounded decision/export slice; the full P1 gate still requires streaming, verified sources, comparison/branching and steering. See `qa/DECISIONS_EXPORT_REPORT.md`.


## P1 saved proposal comparison — v1.5, 2026-10-23

Owner authorized side-by-side comparison using saved replies, tests and continued approval gating without API spending or global changes. The fixed pilot's two independent proposals now share a run/question context with separate scrolling and provenance metadata. Missing, failed and partial replies remain explicit. A read-only persisted snapshot preserves unsaved draft edits and grants no model/task permission. Schema v3 is unchanged; selection is ephemeral. Richer comparisons, branching, verified research, streaming and mid-run steering remain P1 work. Evidence: `qa/PROPOSAL_COMPARISON_REPORT.md`.


## Local AI foundation — v1.6, 2026-10-23

Owner asked to continue local-AI work. Start with metadata readiness and tested adapter/controller before runtime/model installation. Native checks distinguish runtime app presence, reachable local service, installed/loaded models and local-only policy. A bounded Ollama trial requires verified local weights and one-use approval; it is transient and separate from saved councils. No actual model is installed or benchmarked in this slice. Next concrete stage is runtime/model choice and size review, installation without changing existing Claude/Codex settings, then measured inference and durable/mixed Roundtable integration. No automatic download, server start or provider fallback is authorized by the UI. Evidence: `qa/LOCAL_AI_FOUNDATION_REPORT.md`.

## Local Ollama installed-trial follow-up — v1.6.1, 2026-10-24

Owner approved the runtime/model download and real planning test. Workspace-local standalone Ollama with Qwen2.5:3b has successful native approval/inference evidence, isolated manual startup, preserved global settings and no API spending. Earlier capped Qwen3:4b attempts remain recorded as failures. The source ZIP intentionally omits installed runtime/weights. This closes first local inference only; durable local history, mixed councils, routing and creative-workload memory/quality benchmarks remain future work. See `qa/LOCAL_OLLAMA_TRIAL_REPORT.md`.

## Local project brief slice — v1.7, 2026-10-24

Owner asked to keep improving. Address generic local answers with an optional reviewed per-session brief, rather than automatic private-file ingestion. Explicit saving persists the whole frozen draft; inclusion remains a separate default-off choice, exact approval shows context, and payload/schema v4 protects it from older writers. No live inference is performed in this slice. Next: a separately approved real contextual question to judge usefulness, then durable local replies and mixed-provider councils. Source and evidence: `qa/LOCAL_PROJECT_BRIEF_REPORT.md`.

## Local reply history slice — v1.8, 2026-10-24

Owner authorized saving local replies in sessions with tests and continued approval gating, no global changes or API spending. Explicit save now persists an immutable reply plus the whole reviewed session. Read-only history preserves actual original inputs and reported provenance; v5 migration blocks older writers. No real model run occurs in this slice. Mixed local/cloud proposals, local reply Markdown/decision links, richer status/event history and independently verified sources remain separate future work. Evidence: `qa/LOCAL_REPLY_HISTORY_REPORT.md`.

## Auto team and Customize team slice — v1.9, 2026-10-24

Owner-authorized native builder now supports mixed Codex/Claude/installed-Ollama teams and distinct requested models within any single provider, bounded to 2–4 participants plus review/brief. Exact per-run approval, no fallback/spending changes, saved setup and terminal replies, first-two comparison and Markdown are fixture-tested. This closes team selection/routing UI implementation, not real multi-model entitlement or quality evaluation. Next bounded choices: a separately approved real small team test; then clearer streaming/events, durable crash recovery, richer comparison/branching and source verification. Hosted DeepSeek/other API providers, model download management, project execution and release remain outside this slice.

## Codex Auto team runtime follow-up — v1.9.1

A real native 2-participant/4-call Auto team through existing ChatGPT login now passes, with requested Sol/Astra choices, saved result reopen and no restored approval. This closes that small Codex runtime check only. Backend model IDs are unreported; Claude-only/mixed/local team runtime tests, broader quality/performance, streaming and crash recovery remain separate work. Added prompt policy against restored approval and stronger default fixture isolation. No automatic follow-up inference. See current trial report before selecting the next product slice.

## Mixed runtime follow-up — v1.9.2

Real Codex/Claude/installed-Ollama Auto testing closes the bounded mixed-route experiment only; see exact initial/fixed acceptance in current report. Corrected conflicting local review instructions and made frozen local identity visible. No global changes, new API provider, runtime download/start or automatic future inference. Streaming/progress, richer comparison, reviewed team context, recovery and broad creative-workload quality remain owner-selected future slices.


## Guardian sample native follow-up — v1.10.1 candidate

Three native sample approval/results/normal-Quit/reopen cases now pass, alongside117 Swift and101 Python tests. Fixed concurrent directory/schema initialization, future-version migration protection, explicit preparation readiness and dark controls; test-runner sandbox remains read-only. This closes the scoped native gap, not production archive/removal, server recovery or full visual/owner acceptance. Next bounded product work: selected-fixture protected capture policy and exact read-only manifests. Evidence: `qa/GUARDIAN_NATIVE_ACCEPTANCE_REPORT.md`.

## Guardian saved scanner plans — v1.11.0 candidate

The next bounded slice now connects the existing protected scanner to immutable saved metadata previews. Capture and Downloads policies, explicit destination observations, collision/capacity blockers, separate recheck status and local history are tested without enabling execution. Native fixture evidence and exact counts are in `qa/GUARDIAN_ARCHIVE_PLANS_REPORT.md`. Next useful work is a separately scoped, approved non-overwriting copy/verification flow for an exact selected plan, with stale-source revalidation, recovery evidence and failure handling. Server policy, content/active-use verification, retention/redundancy, broad accessibility review and removal remain open; no saved preview grants those permissions.

## Guardian approved local copy — v1.12.0 candidate

Owner authorized the bounded saved-plan copy/verification slice with generated sample folders, tests, approval gating and no removal/global changes/API spending. Exact one-use approval now dispatches a checkpointed local copy into an exclusive new folder, followed by independent full source/copy SHA-256 verification. Records, interruption and explicit read-only existing-copy checks survive reopen; previews remain immutable. Trial bounds are 50 candidates/16 MiB per file/64 MiB total. Actual acceptance: `qa/GUARDIAN_COPY_REPORT.md`. Next useful work is a separately scoped restore test for these copied plans, followed by larger-capture resource/failure testing and explicit server onboarding. This is not restore proof, redundancy/retention or cleanup authority; removal stays disabled.

## Guardian saved-copy restore verification — v1.13.0 candidate

Owner authorized a separate approval-gated restore/verification slice using sample folders, tests and normal save→Quit→reopen, with no removal/global changes/API spending. A verified copy now provides immutable content evidence for recovery into an exclusive new folder even while originals are unavailable. Separate durable restore outcomes, one-use exact approval, failure/interruption persistence and read-only reconciliation extend the current architecture. Evidence: `qa/GUARDIAN_RESTORE_REPORT.md`. Next useful scope is larger-capture resource/failure testing before explicit server onboarding. Metadata preservation, crash/power-loss guarantees, server credentials/transfers, redundancy/retention, broader accessibility and product acceptance remain open. Removal stays disabled.

## Guardian boundary and failure testing — v1.14.0 candidate

Owner authorized larger-capture/failure testing in sample folders, tests, approval gating, no removal/global changes/API spending. Tested the current byte/count boundaries with streaming round trips and worker-only resource measurements, oversized metadata refusal, actual partial writes before injected errors/kill/timeout/Quit and no restart/repair on reopen. Fixed receipt full-read/stability handling, readable storage causes and review/worker capacity consistency. Evidence: `qa/GUARDIAN_LARGE_FAILURE_REPORT.md`. Caps stay 16 MiB/file/64 MiB/batch/50 files/45 seconds. A separately reviewed larger-capture profile, realistic slow/external-volume failure behavior, power-loss durability and explicit server onboarding remain future choices; local sample success does not authorize removal or server access.


## Isolated UI implementation worker — v1.16 candidate, 2026-10-24

Implemented the next bounded creative slice through the existing subscription/local turn adapter and SQLite library. Strict appearance data becomes literal Swift source and a one-file diff, then four fixed reviewed sources compile in a new UUID folder. Generation/build approvals are separate and never restored. Real one-call Codex, fixture native lifecycle and actual standalone compiled-preview acceptance pass; exact counts and known failures are in `qa/UI_IMPLEMENTATION_WORKER_REPORT.md`. General code-writing agents, source apply/install, animation, image generation, multi-worker project orchestration, crash/power-loss recovery and full accessibility/visual owner acceptance remain open.


## Retro tech and motion — v1.17 candidate, 2026-10-24

Shared app typography, technical grid/corners/route strip and gentle portrait/hover/route/help animation extend the current shell and preview renderer. Requested motion is per-launch UI state; OS Reduce Motion and inactive scene handling take precedence for portrait motion. Help expands above its stable action row. No core/provider/storage/Guardian behavior or global setting is changed. See `qa/RETRO_UI_REPORT.md` for actual native checks, temporal frame evidence and retained limitations. Layered facial/sprite animation, voice/lip-sync, new asset production, performance/energy measurement, full accessibility and owner visual acceptance remain future work.


## Pixel interface and Butler character layers — v1.18 candidate, 2026-10-24

Owner requested facial expressions/gestures and more fun pixel-art/retro-tech styling. Added an original 5×7 process-local display font, pixel motifs/navigation and stepped panels, preserving readable body text. Native code layers animate the unchanged portrait's eye displays, head nod and small robot wave; Help provides explicit local controls. No image/font/model download, inference or global font installation. Existing model/build/storage approvals remain separate. Actual tests, failed initial payload attempt and remaining acceptance limits are in `qa/PIXEL_BUTLER_REPORT.md`. Richer full-body sprite sets, voice/lip-sync, art-production workers, comprehensive font/language/a11y coverage and performance/energy measurement remain future work.

## Reactive Butler and pixel navigation — v1.19 candidate, 2026-10-24

Owner requested richer expressions, thinking/beard-scratch gestures, better pixel tab icons and reactions to real approval/working/success/error states. The next bounded slice adds a read-only presentation reducer/subscriber, distinct checking/waiting/approved-work/outcome states, twelve expressions and nine original navigation sprites. Existing provider execution and approval/storage backends remain unchanged. Review caught capped-output and history-refresh false-success risks; both are fixed with regression coverage. Actual tests and retained caveats are in `qa/REACTIVE_BUTLER_REPORT.md`. Further work: owner visual feedback, refined hand/head artwork and full-body sprite choreography, comprehensive accessibility/energy checks, and broader diagnostics/check-job event coverage. No automatic execution/app replacement.


## Native workspace/character continuation — v1.21,2026-10-25

Actual bounded work: retro-PC identity, native title/commands, recent saved-session Dashboard, reviewed profile/task starters with separate saved sessions, complete matching-arm character clips, and relevant navigation-only Butler help. See `qa/ART_DIRECTION_REPORT.md` for exact native/core evidence and the failed fresh real-discussion attempts. No complete new three-model peer discussion or broad planning-quality claim.

Next priorities after this candidate: owner visual feedback and longer character acting/worker-preview parity; diagnose Claude readiness without repeated blind generation; session branching/mid-run steering and verified-source workflow; durable per-project decisions/task memory; connected Agent Studio/worktrees/diff review. General source editing, external editor/model management and production storage are separate bounded slices. Preserve approvals and original work; Guardian removal stays disabled.


## Versioned worker artwork continuation — v1.22, 2026-10-25

The existing appearance worker now supports exact legacy four-source/still-art and new five-source/three-sheet animated contracts. New builds reuse trusted reviewed character code/art, not model-written animation code. The native preview labels its current renderer and falls back explicitly if reviewed artwork differs; the retained standalone binary preserves its original build. Independent review and offline/native evidence are in `qa/WORKER_PREVIEW_PARITY_REPORT.md`. General source editing, asset generation inside BeanieKit, apply/install and project memory remain separate work.


## Reviewed project memory — v1.23, 2026-10-25

The next useful continuity slice adds local per-profile memory, complete saved owner-decision references and explicit context selection into separate reviewed sessions. No private-file indexing, automatic context injection, shared permission or model-generated memory. A memory comparison and session write share one SQLite transaction. Project edits remain separate from historical questions. The legacy 2048-byte team UI gate is aligned with the existing 8192-byte cloud plan bound; local proposal compilation is preflighted at the unchanged 4096-byte limit before any provider can start. Runtime peer growth still has bounded stopping. Native/offline evidence and future work are in `qa/PROJECT_MEMORY_REPORT.md`. Task/build/review/artifact linking and scoped repo work remain next continuity work, not implemented status.


## Butler acting review — v1.24

An enlarged local Character Stage now uses actual production artwork/timing with finite playback and explicit still steps. Scratch contact/withdrawal is ordered, including frame 8 and exact rest. No provider or storage authority. Continue visual review of generated-pose silhouette variation and broader character acting; an offscreen render benchmark does not establish displayed frame pacing, energy use or naturalness. Exact scopes: `qa/BUTLER_STAGE_REPORT.md`.


## Project work continuity — v1.25

The next useful flow keeps one saved decision, intended outcome, acceptance criteria, existing appearance build and owner assessment together. Independent additive local work records have bounded immutable provenance, checked exact build references, optimistic revisions and append-only owner reviews. Scope changes make older acceptance historical; reopening grants no execution and reads no artifact files. General agent execution, task-to-Roundtable continuation and arbitrary asset links remain separate work. Current native/core evidence is explicitly scoped in `qa/PROJECT_WORK_REPORT.md`.


## Clear Roundtable outcomes — v1.30

Actual bounded work: pinned pixel outcome panel, precise reply/attempt/usage/persistence display, saved-builder outcome after reopen and controlled-regression fix for post-await progress replacing terminal/other-session evidence. Source review found no remaining blocker. A fresh real mixed discussion was attempted once and stopped at the first Claude request; auth passed but no reply or completed peer discussion is claimed. Exact tests and failures are in `qa/TEAM_OUTCOME_REPORT.md`. Next: diagnose compatibility without blind inference retries, continue Butler acting/visual review, then verified-source planning and scoped implementation/diff review. Guardian remains deferred with removal disabled.


## Owner-corrected next work — 2026-10-26

Product structure is Projects → Roundtable planning/review → Work execution/review, with Toolbox for skills/plugins/behavior, Workshop for BeanieKit customization, and Guardian for reviewed cleanup proposals. General project registration/shared identity and durable execution lineage take priority over further BeanieKit appearance-worker features. Verify with generated website, Godot and audio/C++ fixtures before claiming those project workflows. Skills/plugins management and Guardian cleanup remain actual missing functionality; current catalogues/archive experiments do not close them. See the owner correction in DECISIONS_AND_OPEN_QUESTIONS.md.


### Top-level project context clarification

Replace standalone Projects navigation with the owner's top selector and New project workflow. Implement stable shared project identity, scoped storage/history, draft guards and approval/file-capability revocation before treating the selector as complete. Existing root remains the BeanieKit engine checkout. The context/storage foundation is now implemented in source; actual evidence is in `qa/PROJECT_CONTEXT_REPORT.md`. Next: durable work→source job/build/review lineage and a useful general external-project work loop. Project selection alone does not complete those workers.
