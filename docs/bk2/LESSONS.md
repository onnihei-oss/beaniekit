# Lessons: how this build gets better as it goes

Read this file at the start of every session and before every stage. Keep it under 60 lines. Each lesson is one line: **when** (the situation), **do** (the rule), **why** (evidence: commit, test or report). Merge duplicates, delete lessons that stopped being true. A lesson can tighten how you work. It can never loosen the hard limits, the off-limits list, the truth map or a test gate.

## Before the build (from the plan critique and earlier reports)
- When adding Swift files: keep them flat as `macOS/BeanieKit/BK*.swift`. Why: fixture scripts copy that folder without subfolders.
- When editing `BeanieKitApp.swift` or `MultiFileWorkView.swift`: keep the lines fixture scripts patch (`RoundtableLibrary(`, `await TeamCatalog.load()`) unique. Why: scripts replace by exact string with a count of one.
- When changing launch or navigation: the classic shell must still open on Classic Roundtable with the "Open saved…" button. Why: every native UI test waits for it.
- When rebuilding the app: use the "BeanieKit Dev" signing identity. Why: ad-hoc signing raises a Keychain dialog after every rebuild (FIX_REPORT issue 2).
- When code runs at launch or in fixture mode: never read the Keychain. Why: a modal dialog hangs an unattended run.
- When compiling in a temporary folder: use an ASCII path. Why: the installed compiler crashed with a Unicode TMPDIR (FEATURE_STATUS v1.39).
- When taking screenshots: XCUITest `shot()` and `xcresulttool` from a fixture workspace only. Why: `screencapture` and `osascript` raise permission prompts, and real data would land in `qa/`.
- When touching the pixel font: leave the embedded one alone and use "Beanie Pixel Ext". Why: `tests/test_pixel_font.py` pins the checksum.
- When renaming Butler to Harri: change view strings from an allow-list only. Why: about 200 `butler.*` identifiers, prompt text and a hashed asset depend on the old name.
- When a UI suite is running: do nothing else that needs the screen. Why: the tests take over keyboard and mouse.

## Learned during the build
(add below, newest first, with the stage and date)
- When an existing UI suite fails beyond its baseline and its tests cannot be edited: run the same `-only-testing` cases on the base commit in a detached worktree before looking for a cause in the branch. Why: three creative failures looked like a shell regression and took an hour of frame experiments; the base commit failed identically (S7, 2026-11-24).
- When a stored property is added to an app-target struct (`BKScreenContext`): rebuild with `touch macOS/BeanieKit/*.swift` first, and launch the binary once on a fixture root before a UI run. Why: the incremental `.build` kept a stale copy of the old layout; every Workbench test crashed in "init with copy of BKScreenContext", a clean build did not (S7, 2026-11-24).
- When a UI run is planned after a long quiet stretch: check `ioreg -n Root -d1` for `CGSSessionScreenIsLocked` first. Why: the screen locked after about 75 idle minutes and every test failed "Running Background" (S7, 2026-11-24).
- When a view with an overlay gets `.accessibilityIdentifier`: put the identifier on the view before `.overlay`. Why: applied after, it replaced the overlaid cue's own identifier and test01 could not find `table.moreBelow` (pre-S5, 2026-11-24).
- When a status LED says "running": derive it from a call in flight, not from a seat in a live run. Why: the pre-S5 review caught "Codex running now" while only Claude was calling (722dc06, 2026-11-24).
- When a UI test resizes the window: drag the top-left corner, never the bottom-right. Why: the restored window sat flush with the screen's bottom-right, where the hidden Dock and a hot corner take the drag; S3 test04/07/08 failed until 4a7deed (sections 3–4, 2026-11-24).
- When a UI run says "Timed out while enabling automation mode": run `automationmodetool` and tell the owner; it needs their authentication, and retries only waste the lock. Why: four lane runs failed this way (sections 3–4, 2026-11-24).
- When every UI test fails with "Failed to activate application … Running Background": the Mac is in use; stop the run and ask for an idle screen. Why: three runs failed before testing anything (sections 3–4, 2026-11-24).
- When a review fix changes behaviour: update and run that lane's UI assertions in the same round. Why: two stale assertions (Harri test02, Roundtable test04) failed only after the merge (sections 3–4, 2026-11-24).
- When a plan step needs `git merge`: the project settings deny it; ask the owner to merge. Why: the merge of both lanes was refused three times (sections 3–4, 2026-11-24).
- When a UI test needs saved data: use the app's own fixture modes (`BEANIEKIT_FIXTURE_TABLE=1`), not writes from the runner. Why: the XCUITest runner cannot write the fixture database (S4, 2026-11-24).
- When a screen has run controls above a scroll view: keep them outside the scroll. Why: XCUI reported Pause hittable while it sat under the fixed bar and the click missed (S5, 2026-11-24).
- When putting controls in the 52 pt bar: host them in the window toolbar (`BKWindowChrome` item), never draw them under it. Why: the toolbar takes every click in its strip; S3 test04 and test05 failed until the controls moved into the toolbar item (S3, 2026-11-24).
- When a hosted screen scrolls under the bar: clip the pane and hide macOS 26's scroll edge effect (`BKNoScrollEdgeEffect`). Why: S3 review found page text drawn through the title bar (S3, 2026-11-24).
- When a Workbench UI test counts saved records: count relative to the start of the test. Why: every test in one run shares one fixture workspace; test06 saw 5 cancellations, not 2 (S3, 2026-11-24).
- When a UI test types into a field on a hosted screen: reveal that exact field first, every time. Why: the second path field sat below the pane and the click missed (S3, 2026-11-24).
- When judging the minimum window: measure both shells; classic is 980 × 740, not the spec's 700. Why: test07 and test08 (S3, 2026-11-24).
- When a screen needs a number or a time: check `TRUTH_MAP.md` first; `TableRun` has no start/end time and no stored usage percentage exists. Why: S1 verification 2026-11-24 found six supplied rows wrong.
- When wiring the new bar's Stop: copy today's enablement (`liveRunning` or the source/multi-file worker); a running table is stopped by its own Cancel. Why: `WorkshopStopCommands`, `BeanieKitApp.swift:455-464` (S1, 2026-11-24).
- When the owner's own BeanieKit app is open: copy data, never quit it; UI tests still run beside it. Why: pid running since 2026-11-23 09:50 during K2 and S0, all fixture suites unaffected (S0, 2026-11-24).
- When a Codex call is needed later: send `model` and `-c mcp_servers={}` explicitly. Why: the K4 thread took the owner's config model and global MCP servers (K4, 2026-11-24).

## Time log summary
| Stage | Estimate (h) | Actual (h) | Biggest time sink | Change made for the next stage |
|---|---|---|---|---|
| K kickoff | 1–2 | 3.2 (21:30–00:40, mostly K2's 2 h 20 min of UI suites) | creative UI suite, 87 min | baseline extra UI suites only once (already the plan) |
| S0 | 2–3 | 0.5 | six-test screenshot run, 12 min | reuse K2 results instead of rerunning suites |
| S1 | 1–2 | 0.4 | row-by-row code check (subagent, 2 min) | none |
| S2 | 8–12 | 0.4 (01:15–01:35) | review fixes, one UI rerun each | pinned state specimens in the gallery from the start |
| S3 | 12–18 | 1.6 (01:40–03:10) | toolbar click interception, then the 36 min classic suite | test title bar clicks first, before building the rest of the chrome |
| S4 + S5 (two lanes) | 10–16 calendar | 7.5 calendar (03:25–11:00); lanes about 2.3 h agent time each | UI runs blocked: Automation Mode needed the owner's password (about 3 h), the denied merge, then a window resize stuck on the screen corner | check `automationmodetool` and the resize helper before starting lanes |
| S7 final check | 3–4 | 8.5 calendar (about 13:45–22:15) | UI runs blocked by the Mac: a stale incremental build crashed every Workbench test, a locked screen, the "reopen windows?" alert and notification dialogs only a person could clear; then the 2 h 20 min suite chain and an hour on creative failures that the base commit shares | check lock, leftover test apps and a clean launch before every UI run; A/B unexplained failures on the base commit first |
