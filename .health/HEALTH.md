# BeanieKit health audit

Date: 2026-12-01 | Model: Sonnet (subagent of the codebase-health pass) | Branch: health/2026-12-01
Trend: first audit (no earlier numbers to compare).

## scripts/check --full: PASS (5m48s)
- swift build: pass (30.7s). SwiftLint: pass (no changed Swift files vs bk2/workbench, so nothing linted).
- verify.sh: pass. 443 Python tests OK, 30 shell scripts parse, Swift parser pass (syntax only, not a macOS build).
- swift test: pass. 757 tests, 0 failures, 1 skipped.
- Periphery (report only): ran, 30 findings. 16 assign-only properties, 6 unused properties, 5 unused functions, 1 each unused import/parameter/struct.
  e.g. ButlerArmRig.reviewPhases(duration:), WorkshopCommands.canCancel/cancel, GuardianTrash/main.swift path/device/inode, test helper awaitCount.
- lizard (report only): ran.

## Numbers
- Complexity, CCN>12: Swift 190 functions (Sources + macOS), Python 48 functions (6 dirs, 364 functions, avg CCN 8.2).
- Files over 400 lines: 34 (Swift and Python, incl. tests). Functions over 60 lines: 61.
- Worst Swift functions: StorageReviewView.content 188 lines/CCN 50 (:727); standardReview 158/32 (:138); LocalAIView.body 154/41 (:57); BeanieKitApp.body 150/38 (:671); AutoTeamView.body 136/39 (:50).
- Worst CCN: guardian/storage_review.py storage_report CCN 105 (:638); storage_batch_cli.execute 73; RoundtableStore.saveWorkMutation 69 (:1256).
- Suppressions: swiftlint:disable 0, periphery:ignore 0, noqa 0, type: ignore 0, @available(*, deprecated 0. Trend: first audit.
- SwiftLint baseline: 48 violations recorded 2026-12-01 (.health/swiftlint-baseline.json, 48 entries).
- Swift 6 strict concurrency: 72 distinct warnings, measured 2026-12-01 (not rerun).

## Grades (AGENTS.md areas)
| Area | Grade | Reason |
| --- | --- | --- |
| Sources/BeanieKitCore | C | 757 tests, but RoundtableStore (1413 lines, CCN 69), TableProtocol, TableEngine are big and churn weekly. |
| macOS/BeanieKit | D | Only NativeUI tests; StorageReviewView, BeanieKitApp, AutoTeamView have 130-190 line bodies, CCN 38-50. |
| roundtable/, macOS/RoundtableLive | C | Python tests exist (test_roundtable, team_turn, live); team_turn.execute CCN 44; RoundtableLive has no unit test. |
| guardian/, macOS/GuardianTrash | D | Well tested (restore, failure, copy, batch), but storage_report CCN 105 and delete-like safety; GuardianTrash/main.swift has 5 dead fields. |
| Temp cleanup / delete-like | D | test_temp_cleanup exists, but guarded by owner-approval rules; change only with a plan. |
| webstudio/ | B | One small file (site_audit.py), one test file; scan_project CCN 27. |
| toolbox/ | B | One file (audit.py), one test file; CCN max 17. |
| creative/ | C | 4 tested modules; work_build.execute CCN 37, source_preview.supervise CCN 28. |
| skills/ | C | Markdown only, nothing to test; AGENTS.md uses a placeholder path (skills/<skill>/SKILL.md). |
| prompts/ | B | 5 markdown files, all referenced, no code. |
| scripts/ | C | Shell syntax-checked, test-*.sh UI scripts exist; no unit tests for the Python helpers except a few. |
| tests/ | B | Big (CreativeScreenTests 1648 lines) but green; one skipped test. |
| docs/ | A | Every docs/ path in AGENTS.md table exists. |

## Top 5 hotspots (churn 90d x complexity)
1. Sources/BeanieKitCore/TableController.swift (churn 15, 1249 lines, sum CCN>12 = 151): split rebuiltRoles (:1215, CCN 21) into role-diff helpers; it has TableControllerTests to lean on.
2. macOS/BeanieKit/BeanieKitApp.swift (churn 23, highest in code): body (:671, CCN 38, 150 lines) into scene builders; add a characterization test for switchProject (:65, CCN 29) first.
3. Sources/BeanieKitCore/TableEngine.swift (churn 10, sum CCN 212): dispatch (:301, CCN 50) becomes one handler per message kind; TableEngineTests cover it.
4. macOS/BeanieKit/StorageReviewView.swift (churn 15, 4 functions over 60 lines): extract content (:727, CCN 50, 188 lines) into subviews; guardian-adjacent, snapshot-test with NativeUI tests first.
5. Sources/BeanieKitCore/TableProtocol.swift (churn 10, sum CCN 170): validate (:57, CCN 44) into per-field validators with table-driven tests.
Runners-up: RoundtableStore.saveWorkMutation (CCN 69, churn 5); guardian/storage_review.py storage_report (CCN 105, churn 6).

## Tests: areas with none
- macOS/RoundtableLive and macOS/GuardianTrash (main.swift only, covered just by shell UI scripts).
- skills/ and prompts/ (markdown, nothing to run).

## Doc drift
- AGENTS.md, README.md, CLAUDE.md: every repo path and script named exists (incl. docs table, bk2/workbench branch).
- Only placeholders/non-repo paths flagged by the checker: skills/<skill>/SKILL.md, ~/Applications, /usr/local/bin/claude. No real drift.

## Suggested small fixes (not done)
1. Delete confirmed dead code: GuardianTrash/main.swift assign-only fields and unused reviewPhases in ButlerArmRig/ButlerAttachedRig (Periphery).
2. Add a characterization test for BeanieKitApp.switchProject, then split BeanieKitApp.body.
3. Split StorageReviewView.content (:727) into subviews, one branch, check passes.

## Notes
- Working tree of the repo had uncommitted changes before this task: .claude/settings.json modified; untracked .health/WORKTREES.md, Harri spec, OVERNIGHT_SUMMARY. Not touched.
