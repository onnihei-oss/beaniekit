# BeanieKit 2.0 Workbench: build report

Branch `bk2/workbench` (from `roundtable-v2` 02de870), 2026-11-24. Nothing pushed, nothing merged into `main`. This is a prototype build on this Mac: ad-hoc signed, not notarized, not shipped.

## What was built

| Stage | Result |
|---|---|
| K kickoff, S0 baseline, S1 truth map | done; backup in `~/BeanieKit-backups/2026-11-24/` (copy only, checksums match); `TRUTH_MAP.md` checked against the code |
| S2 tokens, fonts, components | `design/tokens.json` → `BKTheme.swift`; Atkinson Hyperlegible and Beanie Pixel Ext fonts; keys, LEDs, panels, stage bar, status line; component gallery window; Settings › Developer |
| S3 shell | Workbench shell (52 pt title bar with project picker, breadcrumb, Find screen ⌘K, global stops; 176 pt rail; status line); classic shell unchanged and still selectable; Workbench is the build default |
| S4 feed, Harri, Dashboard | `ActivityFeed` (read-only over the existing stores), Harri card and tab, Workbench Dashboard on the feed |
| S5 Roundtable | one Roundtable screen with a Classic, Table switch; Table is a new view over the existing `TableController` (stages, seats, claims, result panel, history, receipt) |
| S6 Work | **skipped by the owner**; Work keeps today's screen inside the shell |
| S7 final check | this report; review fixes ebececa and 29f7698; screenshot tour `qa/bk2/s7/` |

No file on the build prompt's off-limits list was changed after kickoff (checked with `git diff --name-only roundtable-v2..HEAD`). Two near it did change, both on purpose: `.claude/settings.json` was set up at kickoff with the owner present, and the Butler dock was moved out of the app-side `macOS/BeanieKit/GuardianLabView.swift` into `BKButlerDock.swift` byte for byte (S4). The Core engine sources the branch adds are `ActivityFeed.swift`, `RoundtableBoard.swift` and `WorkbenchDesign.swift`, all new files; none of them writes to disk (`ActivityFeed` reads the existing stores, the other two only derive values). Every file the branch adds or changes is listed by `git diff --name-status roundtable-v2..bk2/workbench`.

## What passed (section 6 runs)

All commands from the repository root. The UI suites ran one at a time, with the Mac idle and unlocked.

| Suite | Command | Result | Baseline (`BASELINE.md`) |
|---|---|---|---|
| Swift | `bash scripts/build-mac.sh test` | 721 tests, 1 skipped, 0 failures (on 29f7698, after `touch macOS/BeanieKit/*.swift`) | 683, 1 skipped, 0 failures |
| Python | `python3 -B -m unittest discover -s tests` | 358 tests, 1 error (the known `test_restore_fixture_is_separate_with_no_live_routes_or_production_delay`), on 251d5d7 | 352, the same 1 error |
| Workbench UI (Workbench shell) | `bash scripts/test-workbench-ui.sh` | 22 tests, 0 failures, 0 skipped (shell 8, Harri 4, Roundtable 7, tour 3), on 29f7698; the same 22 of 22 on 8a56eb4 before the review fixes | new |
| Classic native UI (classic shell) | `bash scripts/test-native-ui.sh` | 19 tests, 1 skipped (test11, by design), 0 failures | same |
| auto-team UI | `bash scripts/test-auto-team-ui.sh` | 2 of 2 pass | same |
| butler-motion | `bash scripts/test-butler-motion.sh` | pass | same |
| guardian-batch UI | `bash scripts/test-guardian-batch-ui.sh` | pass | same |
| source-preview guards | `bash scripts/test-source-preview-guards.sh` | pass | same |
| work-preview guards | `bash scripts/test-work-preview-guards.sh` | pass | same |
| workspace-switch guards | `bash scripts/test-workspace-switch-guards.sh` | pass | same |
| archive-plans UI | `bash scripts/test-archive-plans-ui.sh` | 3 of 3 fail | same 3 failed before the build |
| creative UI | `bash scripts/test-creative-ui.sh` | 19 of 63 fail: the 16 baseline failures plus test03, test19 and test54 (see Known gaps) | 16 of 63 failed before the build |
| guardian-copy UI | `bash scripts/test-guardian-copy-ui.sh` | 3 of 3 fail | same |
| guardian-failure UI | `bash scripts/test-guardian-failure-ui.sh` | 3 of 3 fail | same |
| guardian-lab UI | `bash scripts/test-guardian-lab-ui.sh` | 3 of 3 fail | same |
| guardian-restore UI | `bash scripts/test-guardian-restore-ui.sh` | cannot stage ("Cannot safely stage restore delay") | same |
| local-history UI | `bash scripts/test-local-history-ui.sh` | cannot stage ("Unique working-build resource accessor required") | same |
| ui-worker UI | `bash scripts/test-ui-worker-ui.sh` | test01 fails (3 vs 2) | same |
| ui-worker preview | `bash scripts/test-ui-worker-preview.sh` | **not run**: needs a candidate folder from an approved live run | not runnable then either |
| approved live scripts | `scripts/test-approved-*.sh` | **not run**, by rule (live model calls) | not run |

Reviews in section 6: one code review of the whole branch against `roundtable-v2` (4 important findings, all fixed in ebececa: Guardian did not load in the Workbench, the title bar broke after a project switch, older paused runs were offered for resume, seat tiles showed the last run after the table was edited); one fresh-subagent screenshot review of `qa/bk2/s7/` (fixed in 29f7698 or deferred as rows 31 to 33).

## Screenshots

`qa/bk2/s7/01` to `38` (251d5d7), from the final Workbench UI run on 29f7698 (fixture workspace, providers `/usr/bin/false`, no models, no Keychain):
- every rail screen, Table before a run and the ⌘K finder at 1280 × 800, 1440 × 860 and **980 × 752**;
- the Settings window (its Developer tab, twice: see below);
- one fixture table run's result, the Dashboard and Harri after it, at the same three sizes;
- the classic shell at 1280 × 800, 1440 × 860 and **980 × 740**.

`26-tour-settings-window.png` came out identical to `25-tour-settings-developer.png`: Settings reopens on its last tab, so the Engine tab is not pictured. The plan asked for 980 × 700. The window cannot get that short: the Workbench stops at 752 pt and the classic shell at 740 pt (DEFERRED 11). File names carry the size the window really reached.

## Known gaps

- **Creative UI: three failures beyond the baseline, not caused by bk2.** test03, test19 and test54 shrink the window by dragging its bottom-right corner and then check that it is under 1000 pt wide. On this Mac the creative test app's window now opens at 1354 × 918, flush with the screen's right and bottom edges, and the drag does not shrink it; tests 42 and 43 (already baseline failures) stop at the same check. The same two tests (test19, test54) fail the same way on the pre-bk2 code: `roundtable-v2` 02de870, checked out detached in `.claude/worktrees/s7-ab`, `bash scripts/test-creative-ui.sh -only-testing:…/test19… -only-testing:…/test54…`, 2 of 2 fail with "1354.0 is greater than 1000.0". Moving the app's saved window frame off the corner did not help either (restored afterwards). Cause not found; it is in the Mac's state today, not in this branch. The existing tests and fixture scripts may not be edited, so it is recorded, not fixed (DEFERRED 34).
- **Home folder paths in history (DEFERRED 32).** Guardian's "Folders to inspect" lists the real home folder's Downloads, Documents and Code even in the fixture, so four screenshots showed the account name. They are redacted in the tree (0343c37, 251d5d7), but the unredacted images remain in local commits e09fd90 and 69ee589. Nothing is pushed. Decide before any push whether to rewrite those commits; the run itself may only `git revert`.
- **Minimum height** is 752 pt (Workbench) and 740 pt (classic), not 700 (DEFERRED 11).
- **No UI test drives a project switch** (DEFERRED 30); the title-bar fix for it is checked in code only.
- **S6 Work was skipped**: Work is today's screen in the new shell, with classic styling.
- **Hosted classic screens** (Classic Roundtable, Guardian, Work, the Workshop view in Harri › Appearance, the ⌘K finder, the dock) keep their classic look and some "Butler" wording (DEFERRED 12, 18, 22, 31).
- **Table runs have no start or end time** in the engine, so they are not counted in "done today" and the hour chart places them at the session's last save (DEFERRED 14, 24).
- **Not measured:** performance on a large project (DEFERRED 27) and a keyboard-only pass on Roundtable (DEFERRED 28).
- **Signing:** ad-hoc only (DEFERRED 1). The K4 engine trial was blocked by the Codex weekly limit (DEFERRED 2).
- Seven extra UI scripts already failed or could not stage before the build. The build did not fix them (DEFERRED 4).

## What was deferred

`docs/bk2/DEFERRED.md` rows 1 to 34, each with the safe default taken. Resolved since being written: 3, 8, and parts of 12, 22 and 23. The ones that need an owner decision:

| Row | Decision |
|---|---|
| 32 | rewrite the two commits holding unredacted screenshots before any push |
| 11 | whether 980 × 700 matters |
| 16 | which Roundtable mode opens first (Classic today) |
| 20 | the `git merge` deny rule in `.claude/settings.json` |
| 21 | check Notes for stray Quick Notes from 2026-11-24 (the creative suite dragged the window into the bottom-right corner again in this run) |
| 34 | whether the creative suite's window problem on this Mac is worth chasing; `git worktree remove --force .claude/worktrees/s7-ab` removes the A/B checkout |
| 25, 31 | how a stopped run reads; the finder and dock in the Workbench |

## How to switch shells

The shell is chosen once at launch and checked in this order (`WorkbenchShell.resolve`, `Sources/BeanieKitCore/WorkbenchDesign.swift`):
1. **Launch variable** `BEANIEKIT_SHELL=workbench` or `BEANIEKIT_SHELL=classic`.
2. **`BEANIEKIT_ROOT` set** (every test harness and fixture script): classic, unless step 1 says otherwise.
3. **Settings › Developer › Window shell** (stored as `bk.shell` in the app's defaults). Applies after a relaunch.
4. **Build default** `BKShellChoice.buildDefault` (`macOS/BeanieKit/BKShellChoice.swift`), which is `.workbench`.

To go back to classic for good, choose Classic in Settings › Developer and relaunch. To remove the Workbench from the code, revert the stages newest first, down to S3 (e09fd90), in the order `BUILD_LEDGER.md` lists them. Every later stage builds on S3, so it cannot be reverted alone.

## Next owner decision

Whether to keep this branch as it is, rewrite e09fd90 and 69ee589 first (DEFERRED 32), and when to merge `bk2/workbench` into `roundtable-v2` or `main`. The run did none of these.
