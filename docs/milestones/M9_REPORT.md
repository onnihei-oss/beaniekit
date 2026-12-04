# M9 report: polish

Branch `m9-polish`, from `bk2/workbench` after M6 (`v0.6.0`). Date: 2026-11-30. The owner asked to keep improving the app until it looks, feels and works like a professionally built one, with Fable reviews where needed. Four review rounds ran: in each, a Fable reviewer read the latest UI-test screenshots against `docs/bk2/12_DESIGN_SPEC_LOCKED.md`, the fixes went in, and the UI suites ran again. No model was called, nothing was pushed, and no run behaviour changed: the diff touches the macOS views, one Core text line (the preflight summary) and the tests.

## What changed

| Round | Change | Files |
|---|---|---|
| 1–2 | Hosted (Workbench) screens use Workbench keys, square fields and panels, ink eyebrows and Workbench type; no spinners. The Harri dock is one row. Dashboard and Work fixes | `BK*.swift`, `BeanieKitApp.swift`, `TableView.swift`, `LiveRoundtableView.swift` and others |
| 3 | Three helpers that called themselves are fixed (the classic-shell crash). Settings keeps system checkboxes | `BeanieKitApp.swift`, `BKButlerDock.swift` |
| 3 | UI tests launch with `-ApplePersistenceIgnoreState YES`, so a crash in an earlier run cannot cover the app with a "Reopen windows?" alert | `tests/NativeUI/*.swift` |
| 3 | The Table board fits: a smaller header, the question pinned with Convene and Suggest table beside it, one hint line, single-line run captions, a darker scrim. The Harri dock follows Table runs and waits for approval. Dock guidance is one line, the long text is in its tooltip. Inset focus ring on segments. Harri header in one row | `BKRoundtableTable.swift`, `ButlerReactions.swift`, `BKButlerDock.swift`, `BKControls.swift`, `BKHarriScreen.swift`, `BKDashboardScreen.swift` |
| 4 | The run strip is always drawn at one height (a "No run yet" row before any run) with one caption line, so the board no longer jumps between states | `BKRoundtableTable.swift` |
| 4 | One primary key per state: Suggest table until a table is seated, Resume while a run waits, Read the answer after a finished run, otherwise Convene. The Classic shell keeps Preview team as its one primary | `BKRoundtableTable.swift`, `BeanieKitApp.swift`, `AutoTeamView.swift` |
| 4 | Hosted Mode, Objective and swap-model pickers are square picker keys; hosted live limits use − / + keys instead of steppers; hosted sheets have square corners. The classic shell keeps the system controls | `BeanieKitApp.swift`, `TableView.swift`, `LiveRoundtableView.swift`, `BKHosted.swift` |
| 4 | The Work page stays left-aligned at every size, with its three keys on one row; the Guardian closed state is a state panel | `BeanieKitApp.swift`, `StorageReviewView.swift`, `BKPanels.swift` |
| 4 | Numbers that disagreed: the preflight line says "3 drafters", not "3 seats"; the Dashboard says "5 Table runs saved today, finish time not recorded"; the chart legend lists only kinds it draws | `TablePreflight.swift`, `BKDashboardScreen.swift` |
| 4 | The receipt's token value no longer wraps; run rows wrap to two lines instead of cutting words; the finished tick is one solid stroke; the Settings developer pane no longer clips a key, and the tour now shoots both Settings tabs; the Stop key has an inset | `BKRoundtableResult.swift`, `BKLED.swift`, `BKGallery.swift`, `WorkbenchTourTests.swift`, `BKShell.swift` |

## Owner decisions left open

- **Dashboard "Done today" (decided 2026-11-30).** The owner chose to count Table runs by their session's last save. Done in a follow-up commit; the hover note says how many were counted that way.
- **Settings tabs (decided 2026-11-30).** The owner chose the app's own switch. Done in `v0.9.2`, with square picker keys and a plain form in the Workbench Settings.
- **Coral for running Table rows.** The locked spec gives coral to Roundtable, so Table running rows and the stage bar are coral, not teal. Kept.
- **Decorative teal and brass, and the 10–11 pt `WorkshopType` fonts** in the UI-worker-hashed files (see M6). Kept.

## Left as it is

- The Classic shell itself, 16 skipped creative tests and `Butler.png` as the kit file name: as in the M6 report.
- The Fable round 4 verdict: the Workbench screens (Dashboard, Harri, Table) hold together; hosted older screens still show some system controls and their own margins, mainly in the Classic Roundtable and Settings.
- The fixture chip truncates at 980 pt wide (fixture mode only).

## Results (round 4, commit `1a5d62e`)

| Check | Command | Result |
|---|---|---|
| Swift unit tests | `swift test` | 743 tests, 1 skipped, 0 failures |
| Repo checks | `bash scripts/verify.sh` | pass |
| Workbench UI with the tour | `BEANIEKIT_KEEP_WORKSPACE=1 bash scripts/test-workbench-ui.sh` | 23 of 23 |
| Native UI | `bash scripts/test-native-ui.sh` | 19 of 19 (1 skipped) |
| Auto-team, archive plans, UI worker, Butler motion | `scripts/test-auto-team-ui.sh`, `test-archive-plans-ui.sh`, `test-ui-worker-ui.sh`, `test-butler-motion.sh` | 2 of 2, 3 of 3, 1 of 1, pass |
| Guardian lab, copy, batch, restore, failure | `scripts/test-guardian-*-ui.sh` | 3, 3, 1, 3 and 3, all pass |
| Creative UI | `bash scripts/test-creative-ui.sh` | 39 of 41 run (22 skipped). test13 fails as on `v0.5.0` (see M8). test39 failed in the full run and passed alone (1 of 1), as on M6 and M8 |
| Local history | `bash scripts/test-local-history-ui.sh` | not rerun; fails on `v0.5.0` and `v0.1.0` too (see M8) |

Screenshots (local only): the kept test workspace's `WorkbenchScreens.xcresult`, 73 shots.
