# M6 report: one design language, part 1

Branch `m6-one-design`, from `bk2/workbench` after M5 (`v0.5.0`). Date: 2026-11-29. `bk2/workbench` (M7) is merged in, so the gate tested the combination. Part of the owner-approved overnight run. The owner reviewed the first screenshots on 2026-11-29 and asked for two changes before merging: Harri is the only character, and the visual table is the Roundtable's hero. Both are in round 2 below.

## What changed

| Change | Files |
|---|---|
| The older screens take their surfaces and text from the Workbench tokens: canvas, surface, raised, ink and secondary map to `BKColor` ground, surface, raised, ink and ink2. Old and new screens now share one palette. The values were already close (for example canvas `151C22` to ground `171A26`) | `macOS/BeanieKit/WorkshopTheme.swift` |
| The Workbench content area uses `BKColor.ink` | `BKShell.swift` |
| The screen finder (⌘K) says Harri instead of Butler, and searching "harri" finds the Workshop screen (DEFERRED 31) | `WorkshopNavigator.swift`, `WorkshopNavigation.swift` |

## Decided not to do tonight, and why

- **Removing the classic shell.** The owner's rule was to remove it only if every classic suite moves to the Workbench and passes. The native, creative, Guardian, auto-team, local-history and ui-worker suites all launch in the classic shell. The creative suite (63 tests) asserts the classic route header `workshop.route` in about 30 places, uses the classic ⌘1–3 shortcuts, and clicks the classic sidebar 15 times. Moving it is a rewrite of its navigation and many 80-minute runs to settle layout differences (the dock, and the 980×752 minimum). That is one to two days of supervised work, not an unattended night, so the classic shell stays. Recorded as the reason, as the owner asked.
- **The accent colours.** The action, teal and brass accents stay. The design spec gives colour to state only, and these are decoration on the older screens (DEFERRED 22). Replacing them changes the look a lot, so it's the owner's call.
- **Fonts.** `WorkshopType` (monospaced system fonts) lives in `UIWorkerCandidateSurface.swift`, which the Appearance worker stages and hashes as a legacy source. Changing it would turn saved Appearance candidates stale. So the fonts stay, as a listed exception.

## A9 status

Not met yet. The palette is shared. The `Workshop` names remain in the hosted screens (about 900 lines), as aliases where the colours are concerned. The Workbench tour screenshots are below. The Appearance screen still says "Butler" in a few places ("UI + Butler", "Butler stage…", "Butler character"); those strings live in the UI-worker-hashed sources, like the fonts, so they wait for the same decision.

## Results

| Check | Command | Result |
|---|---|---|
| Swift unit tests | `swift test` | 737 tests, 1 skipped, 0 failures |
| Repo checks | `bash scripts/verify.sh` | pass |
| Workbench UI with the tour | `BEANIEKIT_KEEP_WORKSPACE=1 bash scripts/test-workbench-ui.sh` | 22 of 22 |
| Native UI | `bash scripts/test-native-ui.sh` | 19 of 19 (1 skipped) |
| Creative UI | `bash scripts/test-creative-ui.sh` | 61 of 63 (6 skipped). test13 fails the same way on `v0.5.0` (the short test window, see the M8 report). test39 failed in the full run on both M8 and M6, and passed alone on M8 |

Screenshots for the review (local only, git-ignored): `.claude/worktrees/m6/local-data/m6-review/`, six screens: Harri › Appearance (the hosted Workshop screen), Roundtable Classic, the classic approval sheet, Guardian and Work at 1280×800, and the screen finder. The full set of 60 is in the kept test workspace's `WorkbenchScreens.xcresult`.

## Round 2, after the owner's review (2026-11-30)

| Change | Files |
|---|---|
| Roundtable opens on the Table, which is listed first in the mode switch. Switching to Classic is remembered (`bk.roundtable.mode`) | `BKRoundtableScreen.swift`, `BKShell.swift` |
| The table board is at the top of the Table screen, large (540 pt table top, 6 pt pixel chairs) wherever the pane is at least 600 pt tall, compact otherwise. It has pixel chairs in solid role colours, light outlines on empty chairs, seat badges, a glow while a seat works, and a gavel that can be dragged to another seat (PLAN_V3). The question and the Suggest / Convene row sit in a composer pinned under the scroll, so they stay in view with the board. The fixture banner moved into the session bar | `BKRoundtableBoard.swift`, `BKRoundtableTable.swift`, `TablePixelArt.swift` |
| Harri is the only character: the dock, the reaction strip, the Harri feed and the design-kit review use the Harri sprite. The Appearance hero portrait and "Butler stage…" are gone, and "Butler" is now "Harri" in the UI text, the worker preview labels, the creative brief and the UI-worker brief | `BKHarri*`, `WorkshopTheme.swift`, `CreativeStudioView.swift`, Core `CreativeBrief`, `CreativeKit`, `UIImplementationWorker`, `UIWorkerDesign.swift`, `UIWorkerCandidateSurface.swift`, `creative/PreviewMain.swift` |
| The Classic session title, question and notes fields are Workbench insets; the approval sheet uses the Workbench ground and ink and has a fixed height range; the Work limit note is secondary text, not brass; the Guardian picker no longer stretches; the closed storage review fills its pane | `BeanieKitApp.swift`, `LiveRoundtableView.swift`, `GuardianLabView.swift`, `StorageReviewView.swift` |

Editing the UI-worker-hashed sources marks saved Appearance candidates stale. The owner accepted that for the Harri change.

### Left as it is

- New design kits carry the Harri sprite, still under the file name `Butler.png` so saved kits stay readable. A saved UI-worker candidate keeps the portrait it was made with, and the Appearance variant view (`UIAppearanceVariantView`) still draws `ButlerPortrait-v1`; the old rig code stays for them. Internal names (`ButlerPortrait`, `butler.*` identifiers) are unchanged.
- 16 creative tests stay skipped: they check the old portrait's expression and motion controls, which Harri doesn't have (01, 05, 06, 08, 09, 11, 14, 17, 18, 21, 29, 30, 31, 34, 38, 55). Four reaction-flow tests (10, 12, 13, 16) were kept and only lost their expression checks.
- The working-seat glow follows PLAN_V3 but the Workbench spec says no glow: the owner's call.
- From the Fable reviews: the Classic, Work and dock keys are still rounded with teal text, the approval sheet has round corners, and the Appearance slogan is brass (spec: square keys, colour for state only). The Convene key stays cream (the Workbench gives colour to state only); one breadcrumb name for both modes, merging the two finder entries, a `BKStatePanel` for the empty Work screen and the custom segmented switch on Guardian (the tests click the system control) are left for later.

### Round 2 results

| Check | Command | Result |
|---|---|---|
| Swift unit tests | `swift test` | 743 tests, 1 skipped, 0 failures |
| Repo checks | `bash scripts/verify.sh` | pass |
| Workbench UI | `BEANIEKIT_KEEP_WORKSPACE=1 bash scripts/test-workbench-ui.sh` | 22 of 23 in the gate; the Harri test02 couldn't reach the question field under the bigger board. Fixed in the test (eed890a), then 23 of 23, and 23 of 23 again after the pinned composer (b704ae0) |
| Creative UI | `bash scripts/test-creative-ui.sh` | 38 of 41 run (22 skipped). Alone: test39 and test56 pass; test13 fails the same way on `v0.5.0` (the dock covers a control in the short window, see the M8 report) |
| Native UI | `bash scripts/test-native-ui.sh` | 17 of 18 run (1 skipped); test02 lost typed characters ("/usr/bin/fa") and passed alone. After b704ae0: 14 of 18, the four Table tests over their 15 s type-to-approval limit (16–18 s) because of a reveal step in the test helper. Removed (d9d1260); tests 14–17 then 4 of 4 |
| Guardian lab, archive plans, restore, copy, failure | `test-guardian-lab-ui.sh`, `test-archive-plans-ui.sh`, `test-guardian-restore-ui.sh`, `test-guardian-copy-ui.sh`, `test-guardian-failure-ui.sh` | 3 of 3 each |
| Auto team, UI worker, Butler motion | `test-auto-team-ui.sh`, `test-ui-worker-ui.sh`, `test-butler-motion.sh` | pass (2 of 2, 1 of 1, pass); UI worker 1 of 1 again after b704ae0 |

Screenshots (local only, git-ignored): `.claude/worktrees/m6/local-data/m6-review/round2/` (13 screens) and `round3/` (the Table after the pinned composer). The `after/` folder holds old pictures from a stale export manifest; ignore it. The creative suite was not rerun after b704ae0: its only change there is the design-kit review, whose test (01) is skipped.

## Owner decisions

1. Review the screenshots, then merge this branch, or ask for changes.
2. The accents: keep teal and brass, or move them to the state colours only.
3. Plan the classic-shell removal as a supervised slice: the creative suite's navigation rewrite.
