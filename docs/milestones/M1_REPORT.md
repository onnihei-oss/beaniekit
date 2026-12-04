# M1 report: green, honest test gate

Branch `m1-green-gate`, stacked on `m0-owner-decisions` (unmerged). Date: 2026-11-28.
Plan: `docs/readiness/READINESS_REPORT.md` section 5, row M1 (gaps G-M1, G-M3, G-M8; R2, R3, R5, R7).

## What changed

| Area | Change | Files |
|---|---|---|
| Restore fixture stager (R2) | The staging needle is anchored on `execute()`, because `verify_original_recovery` also calls `validate()` and the old needle matched twice | `tests/NativeUI/guardian_restore_fixtures.py` |
| Guardian home isolation (G-M8) | Storage review never opens the real home folders when the workspace is in a temporary folder or any fixture variable is set. It shows why instead (`storage.homeClosed`) and runs nothing. Folder labels show `~/…`, never the account name | `Sources/BeanieKitCore/GuardianHomeAccess.swift`, `macOS/BeanieKit/StorageReviewView.swift`, `tests/BeanieKitCoreTests/GuardianHomeAccessTests.swift` (6 tests) |
| Fixture manifest (G-M3) | `PACKAGE_MANIFEST.json` is generated from `git ls-files` (2171 paths; the old hand-kept list had 1833 and missed the current Guardian engine). A test and a `verify.sh` step fail when it drifts | `scripts/update_package_manifest.py`, `tests/test_package_manifest.py`, `PACKAGE_MANIFEST.json` |
| verify.sh (R3) | Checks the manifest, and runs `bash -n` on every `scripts/*.sh` (28) instead of a hard-coded 21 | `scripts/verify.sh` |
| 25 ms poll (R7, DEFERRED 19) | `waitForRun` polls up to 30 s. The pause test first waits for a running call and asserts it saw one | `tests/BeanieKitCoreTests/TableControllerTests.swift` |
| Stale UI suites (R5) | Guardian suites pick the current mode names (Archive plans, Sample lab). ui-worker expects renderer contract 3. local-history stages from `.build/debug` only | 5 Guardian suites, `UIWorkerScreenTests.swift`, `scripts/test-local-history-ui.sh` |
| Creative and native suites | See the next section | `tests/NativeUI/CreativeScreenTests.swift`, `tests/NativeUI/NativeScreenTests.swift`, `scripts/test-creative-ui.sh` |

No app behaviour changed except the Guardian home isolation. Nothing was deleted, installed or sent anywhere.

## Creative and native UI failures, by cause

| Cause | Tests | Fix |
|---|---|---|
| The window opens flush with the screen's bottom-right, where the hidden Dock takes a bottom-right corner drag (DEFERRED 34) | creative 03, 19, 42, 43, 54 | One `resizeWindow(by:)` helper drags the top-left corner, as the Workbench suite already does (4a7deed). test03 shrinks to a target width |
| The same geometry hides a button below the visible scroll area at 980 × 740 | native 05 | Scroll the decision button into view before clicking |
| Seed-mode tests ran in the full suite without their seeded database | creative 41–46 | `test-creative-ui.sh` writes the mode to `local-seed-mode` beside the workspace. The tests skip unless it names their mode. Each passes when run in its own mode |
| One run shares one workspace, so earlier tests create the execution folders that later tests assert are absent | creative 39, 47, 48, and 49–50 once 48 passed and left a `local-data/source-worker` folder behind | Compare a before/after snapshot (`executionSnapshot()`) |
| Old dock or help texts | creative 04, 24, 48 | Current texts from `BKButlerDock.swift` and the help topics |
| Project details became a sheet, which swallows Command-Q and help clicks | creative 24, 32 | Close the sheet first. The ignored Command-Q is recorded below |
| The Diagnostics sheet was left open | creative 04 | Close it |
| The task draft is kept per project now, so typing appended to it | creative 22 | Select all before typing |
| Guardian opens on Storage review, and the removed `guardian.cleanupLimit` text | creative 57 | Assert `storage.homeClosed`, which also checks the M1 isolation |
| Saved verdict text is exposed as `value`, not `label` | creative 62 | Match label or value |
| **Not fixed:** after cancelling an approved UI-worker run, the Butler shows "Ready when you are" instead of "Stopped · no automatic retry". The job itself is saved as cancelled | creative 13 | App issue, recorded as DEFERRED 35 |

## Results

All runs on this Mac (macOS 26.6.2, Xcode 26.5), one suite at a time, screen unlocked and idle, under `caffeinate -d -i -s`.

| Check | Command | Before M1 (2026-11-24 baseline) | After M1 (2026-11-28) |
|---|---|---|---|
| Repo gate | `bash scripts/verify.sh` | aborted at the Python step | pass: preflight, 361 Python tests, 28 scripts `bash -n`, Swift parse |
| Swift tests | `swift test` | 1 flaky test (DEFERRED 19) | 727 tests, 1 skipped, 0 failures |
| guardian-restore UI | `bash scripts/test-guardian-restore-ui.sh` | could not stage | 3 of 3 |
| guardian-lab UI | `bash scripts/test-guardian-lab-ui.sh` | 3 of 3 failed | 3 of 3 |
| guardian-copy UI | `bash scripts/test-guardian-copy-ui.sh` | 3 of 3 failed | 3 of 3 |
| guardian-failure UI | `bash scripts/test-guardian-failure-ui.sh` | 3 of 3 failed | 3 of 3 |
| archive-plans UI | `bash scripts/test-archive-plans-ui.sh` | 3 of 3 failed | 3 of 3 |
| local-history UI | `bash scripts/test-local-history-ui.sh` | could not stage | 1 of 1 |
| ui-worker UI | `bash scripts/test-ui-worker-ui.sh` | 1 failed | 1 of 1 |
| workbench UI | `bash scripts/test-workbench-ui.sh` | 22 of 22 | 22 of 22 |
| auto-team UI | `bash scripts/test-auto-team-ui.sh` | 2 of 2 | 2 of 2 |
| guardian-batch UI | `bash scripts/test-guardian-batch-ui.sh` | 1 of 1 | 1 of 1 |
| butler-motion, source-preview, work-preview, workspace-switch guards | `bash scripts/test-<name>.sh` | pass | pass (exit 0) |
| native UI (classic shell) | `bash scripts/test-native-ui.sh` | 19 run, 1 skipped, 0 failed (2026-11-24); test05 failed on 2026-11-28 | 19 run, 1 skipped (test11, needs a live approval), 0 failed |
| creative UI | `bash scripts/test-creative-ui.sh` | 63 run, 19 failed | 63 run, 6 skipped (41–46, seed modes), 3 failed: test13 (DEFERRED 35) and test49–50 (fixed afterwards, next row) |
| creative seed modes | `BEANIEKIT_TEST_LOCAL_VARIANTS=1\|fail` or `BEANIEKIT_TEST_LOCAL_BUILDS=1\|fail\|cancel bash scripts/test-creative-ui.sh -only-testing:NativeScreenTests/CreativeScreenTests/<test>` | failed in the full run | test41–46 each 1 of 1 in its own mode |
| creative 48–50 after the snapshot fix | `bash scripts/test-creative-ui.sh -only-testing:…/test48… -only-testing:…/test49… -only-testing:…/test50…` | 49 and 50 failed in the after chain | 3 of 3 |

The first full chain on 2026-11-28, before the creative and native fixes, had 14 of 16 suites green, native UI 19 run with 1 failed (test05), and creative 63 run with 19 failed: the same 19 as the baseline.

Not run: `test-ui-worker-preview.sh` (needs an approved live candidate) and every `test-approved-*.sh` (live calls, not approved).

## Unresolved

- **DEFERRED 35:** creative test13. After a cancelled worker run the Butler shows the idle reaction. The cancel path in `UIImplementationLibrary.approve` (`macOS/BeanieKit/UIImplementationView.swift`) never sets a cancelled outcome that the dock shows. To be fixed in an app milestone, not in the test gate.
- **DEFERRED 36:** Command-Q does nothing while the project-details sheet is open: no quit and no message. The test now closes the sheet first. To be looked at with the M6 polish.
- The creative window still opens flush with the screen's bottom-right on this Mac. The tests no longer depend on that, but the cause is unknown.

## Lessons for the next milestones

- Bisect before believing a cause. test05 looked like a manifest or element-type problem. Swapping the old manifest back in proved it was neither, and the failure dump showed the real cause (geometry).
- A read-only triage subagent on a cheaper model, given the log and the test file, sorted 10 failures into shared causes in one pass. Its findings still needed checking: 8 of its fixes held, and 3 more failures were behind them.
- In a suite that shares one workspace, fixing a test can break a later one: test48 passing left a folder that test49 and test50 assert is absent. Run each fixed test together with the tests that follow it.
- Run only the failing tests with `-only-testing` while fixing; keep the full chain for before and after. That cut the fix rounds from about 90 minutes to between 5 and 15.

## Next owner decision

Merge `m0-owner-decisions`, then `m1-green-gate` (merge commits). Tag `v0.1.0` on the M1 merge commit (D1). M2 needs the GitHub username for the bundle id, and a data location inside a backed-up folder (D17).
