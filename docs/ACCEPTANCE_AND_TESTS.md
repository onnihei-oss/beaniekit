# Verification and acceptance strategy

## Project Work result reviews, 2026-10-27

`WorkResultReviewTests` tests real scoped SQLite review persistence, immutable history/caps, privacy, wrong/stale source refusal, changed check/apply/rollback evidence, accepted-save reconciliation, rejected inserts, field/control bounds and cancellation. `scripts/test-workspace-switch-guards.sh` also compiles the actual result-review controller for dirty/Cancel/Stop/Quit/switch/failure/lost-acknowledgement/navigation cases. Creative native test62 covers both verdicts, Cancel, required fields, normal Quit/reopen and historical criteria through fixed offline replies and sample sources. Executed results and any UI-automation limits are recorded separately in `qa/WORK_RESULT_REVIEW_REPORT.md`; a compiled test is not a passing UI flow.

## Decision-to-Work handoff, 2026-10-27

`DecisionWorkTests` covers complete origin, privacy/excluded model context, field/full-record bounds, stale/wrong project source, exact identity reconciliation after later source changes, collision/later-edit refusal, rejected inserts, cancellation and source reservations. The actual native controller harness adds retained pending/files on Cancel, dirty/stale target refusal, accepted-save Stop/Quit/switch ownership, commit-then-lost acknowledgement retry, post-adoption cancellation while SQLite blocks refresh, and direct exact-record adoption despite corrupt unrelated history. Native Creative test61 uses an external project with fixed offline catalog only: decision review Cancel/reopen → save exact Work task → origin inspection → separately review/cancel a new model request → normal Quit/reopen. Native60 preserves apply/backup/rollback. Exact runs, failures and retained limitations: `qa/DECISION_WORK_REPORT.md`.

## Work apply and rollback, 2026-10-27

Run `WorkMutationTests` for real APFS file/backup/metadata checks, later-edit/root/task/candidate conflicts, nested protected-path refusal, injected failures and cancellation, physical-root locking, failed evidence-save retry and actual subprocess exit/recovery. `scripts/test-workspace-switch-guards.sh` compiles the actual native controller and tests apply-review revocation, failed terminal evidence retention, Stop/Quit/switch refusal and save-only retry preserving a later owner edit. Xcode Creative tests59/60 exercise fixed offline proposals, real local compile, separate apply/rollback approvals and normal Quit/reopen using disposable sample folders. Exact runs and limitations belong in `qa/WORK_APPLY_REPORT.md`; no fixed fixture establishes live model quality or owner acceptance. Power loss and adversarial multiwindow/filesystem races remain unverified.

## Project multi-file work and task-to-build evidence — v1.41, 2026-10-26

The current slice requires strict whole-bundle admission; exact task/skill/source provenance; separate one-use generation, staging and local-check approval; unchanged originals; actual installed Swift/C++ library builds without launch; mandatory receipt/input/output verification; retained terminal save failures with save-only retry; project-switch callback revocation; native task/tools/build normal Quit/reopen; and separate honest source-review/JSON findings. See `qa/MULTIFILE_WORK_REPORT.md` for executed evidence and failures. Arbitrary repository builds, runtime behavior, live response quality, third-party plugin installation and owner acceptance are separate unfinished gates.

## Verification levels

1. **Unit / static:** deterministic Python tests, JSON validation, skill metadata, file policy, error handling, syntax. Can run in cloud or Linux.
2. **Mac integration:** SwiftUI compilation, GUI process bridge, agent authentication, actual app state, Xcode accessibility, sandboxed user-approved folder access. Requires macOS.
3. **External integration:** Godot editor, Blender, REAPER/Logic, Playwright browser, server Rclone/Restic, local Ollama. Requires connected owner's environment and explicit permission.
4. **Human acceptance:** real visual/motion/audio review, owner-approved decisions, safe restore drill, reviewed deployment/signing. Never inferred from code tests.

## First-run commands

```bash
bash scripts/verify.sh
bash scripts/mac-ai-workstation-audit.sh
python3 toolbox/audit.py --summary
python3 scripts/link_shared_skills.py
python3 roundtable/team_runner.py --topic 'Evaluate BeanieKit MVP' --mode quick
```

The legacy `team_runner.py --run` remains blocked. Use the native pilot's reviewed per-session approval for authorized live planning. On a Mac with Xcode installed: `swift build` and `swift run BeanieKit` from the repo. Never confuse `swiftc -frontend -parse` (syntax only) with a native SwiftUI build.

## Feature-level DoD

| Area | Proof required before marking complete |
|---|---|
| Native UI | Mac builds/launches; selected views respond; no blocked main thread; persisted settings work after restart; screenshot evidence |
| Agent adapters | Actual authenticated provider command and flag compatibility; output, timeout, error, cancel handling; documented costs |
| Roundtable | Independent role isolation; traceable critiques; saved/reopened session; genuine failure handling; owner selection; no false sources |
| Project memory | decisions persist separately from hypotheses; source/decision edits auditable; selected repo path consent |
| Toolbox | detected CLI/plugin/MCP/model statuses distinguish present, connected, healthy and authorized; no secret leakage |
| Guardian scan | strict allowlists, no symlinks/traversal/active files; real byte counts; no writes in scan; previews explain policy |
| Guardian archive | exact remote read-back checksum + local restore verification on test files, redacted receipt; failures block prune |
| Downloads organizer | no overwrites, undo receipt, test fixture, no claimed reclaimed space for moves |
| Web Studio | built real site in browser at 3 widths, comparisons, axe/keyboard/Lighthouse outputs, user-approved preview deployment |
| Godot workflows | headless parse smoke test plus game/editor runtime capture evidence on actual project |
| JUCE workflows | repeatable build + DSP fixture analysis, pluginval/auval where applicable, REAPER/Logic test owner approval |
| Local model router | real memory, speed and response quality benchmark with other work apps open |
| macOS release | signed/notarized bundle with user approval, security/permission review, rollback and upgrade checks |

## Evidence ledger fields

Each claimed tested item stores: `test_name`, `command/tool`, `hardware/OS`, `date/time`, `input fixture`, `exit code`, `expected`, `actual`, `artifact path`, `reviewer`, `limitations`. No green UI indicator from unverified model text.

## High risk regression suites

- File safety: symlinks, hardlinks, directory traversal, active captures, changed files, false verification, network loss, multiple copies, archive collision, unusable restore, permissions changes, no manifest, malformed config.
- Agent safety: failure handling, cancellation, simultaneous sessions, prompt injection via repository, tool permission escalation, sensitive path leakage and incomplete cost metering.
- Web: missing images, broken links, responsive overflow, keyboard focus, excessive motion, mobile touch targets, font loading and high contrast.
- App: provider absent, server unavailable, failed subprocess, missing Python, script path invalid, too much stdout, window closed mid-task, restart with incomplete state.

## Test ownership

Implementation agent runs relevant tests; independent review agent examines changed code and logs; user performs only truly human visual/audio/server acceptance. Record blockers explicitly.


## Local Roundtable sessions — current bounded checks

`BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX=1 bash scripts/build-mac.sh test`: 34 XCTest tests pass, including 17 session tests. `bash scripts/verify.sh`: 53 Python tests plus structural/shell/Swift syntax checks pass. See `qa/session-evidence/` and `qa/ROUNDTABLE_SESSIONS_REPORT.md` for exact results and independent review.

The native screen launched with local save/open controls and a disabled approval-required Run button. A full manual save/quit/relaunch/open flow remains unverified after the desktop automation connection closed. Reopen behavior is covered through fresh native store/controller instances; that is not a substitute for the outstanding app lifecycle check. The full Roundtable acceptance matrix above remains incomplete; this slice stores drafts, user notes and optional roster snapshots only.


## Native draft lifecycle follow-up — v1.2.1

The previously outstanding draft save/quit/relaunch/open check now passes, including exact non-default options and a notes update in the final rebuilt app. Saved history now exposes a real accessible Open button, which was activated directly in acceptance. Current native and Python suites remain 34 and 53 passing tests. See `qa/NATIVE_REOPEN_REPORT.md` and `qa/native-lifecycle-evidence/`. The preview accessibility-tree automation service crash is recorded separately; no manual snapshot lifecycle test or general VoiceOver audit is claimed.


## Live Roundtable pilot — v1.3

42 native XCTest tests pass. They include single-use approval/replay, edited-input invalidation, local result reopen without approval, partial cancellation, running-session locks, limit validation, v1 migration and encoded result-capacity reservation. Python fixtures cover four-role isolation/critique/synthesis, auth rejection before inference, call/token/time limits, missing usage, partial failures/checkpoints, environment stripping, provider flags, bounded transport, exclusive request consumption and exact Codex setup notice handling. A normal-host macOS fixture proves protected settings cannot be rewritten, renamed or unlinked while allowed runtime files work. Tests never make model calls.

Actual authenticated runs are separate evidence in `qa/LIVE_ROUNDTABLE_REPORT.md`; do not infer GUI interaction from a native-core harness. The desktop automation service's pipe crash leaves the new approval/results screen interaction unverified. Historical draft save/quit/reopen acceptance remains valid for v1.2.1. Full P1 still requires reviewed export, richer interactive behavior and native live UI acceptance.


## Native live approval/results follow-up — v1.3.1

Five Xcode UI tests pass with the real app binary in a separate local test bundle. All execution paths in the disposable helper are restricted to `/usr/bin/false`; long questions and saved genuine replies are fixture data. Tested keyboard focus, exact immutable review, Cancel/Escape, failure persistence, reply expansion/collapse, cancellation and normal Command-Q/reopen. No live calls or permission grants. Source: `tests/NativeUI/`; repeat with `bash scripts/test-native-ui.sh`. Two portable harness regressions bring Python tests to 73; native core tests remain 42. Full evidence and exact scope: `qa/NATIVE_LIVE_UI_REPORT.md`.


## v1.4 decision/export acceptance

Run `bash scripts/verify.sh`, `bash scripts/build-mac.sh test` and `bash scripts/test-native-ui.sh`. Core cases cover atomic confirmation/reopen, stale/foreign review, conflicting saves, duplicate/size/reference validation, legacy v2 migration, decision preservation during terminal-run save and copying, no restored/replayed live ticket, deterministic export inclusion choices, literal Markdown/HTML content, unverified claims and excluded diagnostics. The Xcode suite extends the existing five screen cases with decision cancel/confirm/normal-Quit/reopen and exact reviewed file-save/cancel verification. Fixtures physically reject live provider paths; no new inference is required. Exact outcomes/limitations are in `qa/DECISIONS_EXPORT_REPORT.md`.


## v1.5 comparison acceptance

Use the same verification, native core and zero-model Xcode commands. Seven new core cases cover exact reply/provenance preservation, missing/failed/unrecognized turns, deterministic default selection, persisted snapshots with unsaved drafts, live-ticket revocation without model invocation, empty/read-error handling, failed automatic-run save isolation and reopen/context isolation. Native cases compare both genuine saved replies exactly, verify horizontal placement and unchanged database bytes, close/reopen without approval, select runs, independently scroll long partial replies, preserve a changed draft question and show missing/empty states. No new live provider calls are needed. Exact outcomes: `qa/PROPOSAL_COMPARISON_REPORT.md`.


## v1.6 local-AI foundation acceptance

Eleven core fixture cases exercise fixed route allowlist, metadata-only detection, installed/loaded separation, cloud/remote/malformed/duplicate model rejection, exact approved question and request limits, one-use/replay/dismissal, stale model/policy changes, cancellation, unsupported model/reply data, response bounds and late metadata cancellation. No fake fixture text is represented as actual model output. Native metadata-only UI checks unselected/disabled trial, explicit service check, unchanged SQLite/draft, close/reopen with no automatic request or approval. Real ready-model approval/results screens, model performance and transport redirect/proxy/auth challenge behavior remain unverified; see report. Existing cloud council and saved-data UI regression cases run unchanged apart from an extra readiness button.

## v1.6.1 installed local trial

Normal fixture checks remain `bash scripts/verify.sh` and `bash scripts/build-mac.sh test`. Default `bash scripts/test-native-ui.sh` still compiles only the no-model suite. A separate, explicitly authorized `bash scripts/test-approved-local-trial.sh --approve-qwen3-planning-trial` compiles only the real-local test: exact question/model digest/limits, one approval click, nonempty uncapped reply, app-window evidence and no restored approval/result after reopen. It requires the already installed running local-only daemon; no installation, automatic retry or cloud provider fallback. A per-process native sandbox probe separately checks denied external connect, outside writes and identity-data reads, plus allowed workspace writes/loopback. See the trial report for actual outcomes; tests do not establish a general model-quality benchmark or cancellation stopping server computation.

## v1.7 project-brief acceptance

Core tests cover exact opted-in request content/default omission, UTF-8 and combined limits, stale/replayed approval, immutable reply provenance, explicit save/reopen/copy/clear, stale review/store conflicts, context retained through decision and terminal cloud-fixture saves, Markdown omission and v3 migration/old-app rejection. Native cases edit/save a Unicode brief, discard later unsaved edits, preserve draft/notes, normal Quit/reopen with inclusion off, show the exact frozen brief, cancel/Escape revised reviews and block oversized included context. The ready-metadata case uses an already running local-only qwen2.5:3b service, skips if absent, and never clicks Approve. Existing provider fixtures stay false-only. No new real generation is required. Exact results and limits: `qa/LOCAL_PROJECT_BRIEF_REPORT.md`.

## Local reply history acceptance — v1.8

See `qa/LOCAL_REPLY_HISTORY_REPORT.md`: core fixtures cover explicit save/no autosave, exact provenance/reopen/copy, failed/stale/conflicting saves, duplicates, ten-record/encoded-size bounds, cap/unknown states, v4 migration and approval/cloud/Markdown privacy. Production native UI checks saved/empty histories and untouched unsaved drafts; a separate no-network fixture executable exercises actual approval, fixed reply, explicit save and normal Quit/reopen. No real model generation is part of acceptance.

## Auto / Customize team acceptance — v1.9

Run `bash scripts/verify.sh`, `bash scripts/build-mac.sh test`, `bash scripts/test-native-ui.sh` and `bash scripts/test-auto-team-ui.sh`. The last builds a separate in-memory fixture executable, never a live provider route. Core tests cover single-provider distinct models, mixed provider inclusion, honest reuse, bounds/catalog filtering, exact routing/initial independence/later peer context, one-use approval, failed/unknown/capped stopping, token/time limits, cancellation/late-close saves, changed local weights, persistence/migration/copy and custom proposal/Markdown provenance. Python fake runners check explicit model argv, auth/environment/credit-family rejection, no relabelled reported Claude model and hash-bound replay consumption.

Native fixture cases cover Codex-only distinct selection, mixed customization/focus/reviewer/summarizer, save/cancel/normal Quit/reopen without approval and local-only reuse plus approved fixed replies/reopen. Production case13 verifies saved custom comparison focuses/requested vs unknown actual identities and untouched drafts/DB. Exact counts, failures/corrections, screenshots and no-generation/settings audits are in `qa/AUTO_TEAM_REPORT.md`. No test proves new real model availability, subscription entitlement, performance or model quality.

## Real Codex Auto team acceptance — v1.9.1

Only `bash scripts/test-approved-codex-auto-team.sh --approve-codex-auto-team-trial` selects the real native trial. Ordinary verify/UI commands never invoke it. It confines a single run to the exact synthetic BeanieKit question, fixed installed Codex path and Sol/Astra/Astra/Sol sequence; native one-use approval, hash-consumed turns, ChatGPT-only auth and existing restrictions remain. First live attempt passed, including save/normal Quit/reopen without approval. Final prompt clarification uses core/in-memory UI fixtures only. Default generated team helpers reject execution, with regressions for missing opt-in, mutually exclusive modes, wrong model/provider/question/path/timeout, extra turns and second run. See `qa/CODEX_AUTO_TEAM_TRIAL_REPORT.md` for actual counts, token/time/model limits and integrity evidence.

## Mixed native Auto team — v1.9.2

`bash scripts/test-approved-mixed-auto-team.sh --approve-mixed-auto-team-trial` is a separately opted-in real test, never part of default suites. It asserts actual Auto model/provider choices, local digest and fixed limits before one approval, then checks full results/normal Quit/reopen with no restored permission. After a demonstrated role mismatch, stricter native critique markers and full LocalAIAdapter fixture routing tests verify distinct phases while preserving all limits. Two separate approved live runs are disclosed; no hidden retry. `qa/MIXED_AUTO_TEAM_TRIAL_REPORT.md` records actual counts, original replies, final quality limits and settings/daemon integrity.


## Project decision-to-preview review — v1.25

Run the isolated Swift command in `qa/PROJECT_WORK_REPORT.md`, plus `bash scripts/test-work-preview-guards.sh` for the actual native preview-library state machine without windows/providers. Core216 and the native record save/discard/profile/Quit/reopen case passed. The actual five-source preview compiler succeeded before a test-only menu selector failure. Corrected full-flow and shared-import UI verification are still open after three Xcode automation-start timeouts, including a fresh fixture; these are not counted as passing cases. No global permission setting may be changed as a workaround. Once the native test environment is available, rerun only test26/test33 with a new result bundle; preserve existing built evidence and working apps.


## Project-context continuation — 2026-10-26

Current focused Swift77 and full offline Python242 pass. Seven workspace tests cover bounded folder metadata/privacy and duplicate-name distinction; append-only/CAS registry persistence/rejected writes; per-project sessions/memory/work/source/build isolation; missing/swapped/empty store refusal; selected-project defaults/reopen without approval; cross-scope staging/compilation lookup refusal. Existing source tests include an actual local compile/signature/save/reopen. This is not a full Swift suite claim.

`bash scripts/test-workspace-switch-guards.sh` compiles actual native settings/controller sources into a disposable offscreen entry point. It verifies dirty-switch refusal, exact source/review/controller restoration after an injected registry write failure, successful retirement/reactivation, stale approval refusal and file/epoch revocation when changing and returning between generated engine roots. It starts no model or generated candidate compiler. `bash scripts/test-source-preview-guards.sh` retains the separate actual native review/handoff guard regression.

Final native case IDs, timings, failure history and independent fixture-database checks are recorded in `qa/PROJECT_CONTEXT_REPORT.md` and `qa/project-context-evidence/native-results.json`. Cases56/57/58 exercise the new top-menu saved-work handoff, six routes and two project histories through normal Quit/reopen. These fixed-client checks do not establish provider authentication, live quality, general agent execution or owner aesthetic acceptance. Xcode is the only native automation used; no source Run or Guardian removal enabled.
