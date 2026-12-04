# S5 Roundtable lane notes (branch bk2/s5-roundtable, from bk2/workbench 62e58dd)

Written for the lead. The ledger, DEFERRED and LESSONS were not edited.

## What was built
One Workbench screen with a Classic | Table switch (`BKSegmentedSwitch`). The mode follows the route: `.roundtable` is Classic, `.table` is Table, so the rail, the screen finder (⌘K "Table") and the breadcrumb work as before. Default is Classic, so every existing Workbench test that expects the classic flow on "Roundtable" still holds.
- Classic hosts the unchanged `RoundtableView` (same approvals, saved data, identifiers). Only a switch header sits above it.
- Table is a new view over the existing `TableController` / `RoundtableLibrary` (no engine change): session keys, title, question, stage bar of the nine real engine stages, six seats (model, role, state, cost of that seat's own calls from `TableCall.costUSD`), table screen (current stage name; "challenge round N of M" only when `run.challenge` is non-empty), mode/table/tier/project pickers, High stakes / Same family / Private toggles, Suggest, preflight, Convene, run controls (Pause, Cancel run, Resume run, Pause options), log, result document, 300 pt result panel.
- Result panel: claims (only when `run.edit` exists) with the four real marks by name and a margin-note count; budget = caps before and during a run, the receipt after; run history. Below 1180 pt the panel hides behind a "Show result panel" key (overlay).
- Disputed claims (margin notes) are notched coral panels with dissent, evidence and the editor's ruling.
- The existing `TableApprovalSheet` and `TablePauseSheet` are reused as they are (⌘↵ unchanged). Nothing is approved in code.
- Not built (truth map): Findings/Plan/Prompt, Send to Work, "Add a note for both", live spent figure, packet animation. The only loop is the stage-bar march on a stage that is working (coral, 4 steps, off with Reduce Motion / effects Off).

## Files
Added: `macOS/BeanieKit/BKRoundtableScreen.swift`, `BKRoundtableTable.swift`, `BKRoundtableBoard.swift`, `BKRoundtableResult.swift`; `Sources/BeanieKitCore/RoundtableBoard.swift` (read-only derivations); `tests/BeanieKitCoreTests/RoundtableBoardTests.swift`; `tests/NativeUI/WorkbenchRoundtableTests.swift`; `qa/bk2/s5/*.png` (12); this file.
Changed: `macOS/BeanieKit/BKScreenRegistry.swift` only the `.roundtable, .table` case (one line replaces two). `BeanieKitApp.swift`, `BKShell.swift`, the engine, the classic `TableScreen`/`TableView`/`RoundtableView` are untouched.

## Tests (all in this worktree)
- `bash scripts/build-mac.sh test`: 700 tests (691 baseline + 9 new), 1 skipped, 0 failures on the final run. Note: `TableControllerTests.testOwnerPauseStopsBeforeTheNextCallAndResumeFinishes` failed twice right after a rebuild (timing: the 25 ms poll misses the pause) and passed on rerun; engine untouched. Treat as an existing flaky test.
- `python3 -B -m unittest discover -s tests`: 358 tests, 1 error (the known `test_restore_fixture_is_separate`).
- `bash scripts/test-workbench-ui.sh -only-testing:NativeScreenTests/WorkbenchRoundtableTests`: 7 of 7 pass (test01 switch, 02 slow run to result with claims and receipt, 03 scripted pause sheet and resume, 04 owner Pause/Resume/Cancel, 05 history older run read-only, 06 Classic fixture flow with approval and cancel, 07 minimum window).
- Full `bash scripts/test-workbench-ui.sh`: WorkbenchRoundtableTests 7/7; WorkbenchScreenTests 5 of 8: test04, test07 and test08 fail on the window resize ("1354 is not equal to 1280/980"): the corner drag in their `resize(to:)` does not shrink the window in this session. See "Open points" for the baseline check.

## Screenshots (qa/bk2/s5/)
01 table before a run, 02 running with the march, 03 pause sheet, 04 paused bar, 05 result with claims and receipt, 06 result document, 07 history older run, 08 Classic with switch, 09 Classic approval sheet, 10 minimum window, 11 minimum window with panel, 12 cancelled.

## Open points (safe default taken, candidates for DEFERRED)
1. Default mode is Classic (keeps existing Workbench tests and the Classic regression path). Table opens through the switch, the "Open the table" button or ⌘K.
2. Evidence is always shown as skipped ("There is no evidence check in this version"): the engine records that skip itself; the receipt text is reworded in the Table view only.
3. Fix reads as skipped ("The audit left nothing to fix") on a complete run with no fix call.
4. Claims summary shows when `run.edit` exists, even on a failed run; the full result document keeps the classic rule (complete or paused only).
5. Seat cost shows only where the call reported a cost (OpenRouter); subscription and local seats show no figure.
6. Session keys, run controls and stage bar are fixed above the scroll so Pause and Cancel are reachable at any scroll position (found by test04: with them inside the scroll a click hit the bar).
7. Reused as-is, still system-styled: approval sheet, pause sheet, seat popover, preflight popover, `TableFailureView`, follow-up sheet, saved-sessions list is restyled copy.
8. Receipt is a ruled list in the panel (the cream till slip is not used in the Table view).
9. Hover/pressed/focus/disabled: keys, switch, check toggles and seat tiles have them; the history rows have hover only via the selected row style (no separate hover fill). Candidate polish.
10. WorkbenchScreenTests test04/07/08 (window resize) fail in this run with the window stuck at 1354 wide. I tried to rerun them on the unchanged base commit 62e58dd in a temporary worktree (since removed) but macOS then refused UI automation ("Timed out while enabling automation mode", twice), so whether they also fail on the base is NOT verified. My own minimum-window test passes by resizing twice. The lead should rerun those three on `bk2/workbench` and on this branch.

## Lessons
- A fixed header over a scroll view hides controls that are scrolled under it, and XCUI still reports them hittable: keep run controls outside the scroll.
- Identifiers on a TextEditor/TextField wrapped in `BKInset` must sit on the control itself.
- A seat tile with `.accessibilityElement(children: .ignore)` needs `.accessibilityAddTraits(.isButton)` to be found as a button.
- Run a first resize before the real one in UI tests; the first drag after launch can be ignored.

## Review fix round 1 (S5 review)
Fixed in S5's own files only (`RoundtableBoard.swift`, `BKRoundtable*.swift`; no engine edits):
1. Editor and auditor seats resolve from the stored run after it ends (`RoundtableSeatResolver`); the "Editor: strongest seat" rule text hides once a run is shown.
2. Seats with no call on a cancelled, failed, capped or interrupted run read "not reached", not "waiting its turn" (paused and live runs keep "waiting").
3. Run strip: one line for a run that ended early (who or what stopped it from the stored state and error, which stages are kept, what to do) and a next-step line for a finished run. The receipt words a call cut off by Cancel as such, not as "a call it did not plan".
4. A live run that is not saved yet shows a "Run N · working" history row.
5. "Read the answer" key in the run strip scrolls to the result.
6. Budget: "OpenRouter cap", "These are the caps", thousands grouped with a no-break space ("100 000"), "In total" as seconds, minutes or "m min s s", values no longer truncate.
7. Resume run: hint "Calls models again within the same caps" plus the caps in a line under the strip.
8. Receipt tokens: "at least 3 600; some calls did not report usage".
9. Stage bar uses four-letter labels (`ViewThatFits`) when the full names do not fit; the overlay result panel has a scrim, a title row and a Close key (Esc).
10. History rows add the first words of the stored question and, when stored, the challenge round count.

Known exceptions (item 11, not fixed): reused system-styled approval and pause sheets, Classic's rounded keys, and the fixture-only token shown in screenshot 09.

Tests: `bash scripts/build-mac.sh test` 708 tests, 1 skipped, 0 failures (700 + 8 new). `python3 -B -m unittest discover -s tests`: 358, 1 known error. The Workbench UI run for WorkbenchRoundtableTests did NOT run: "Timed out while enabling automation mode", twice. The UI tests gained two assertions (run summary on cancel, panel close key) that have not been executed, and screenshots 02, 05, 07, 10, 11, 12 in `qa/bk2/s5` are still from before this round.

## Undo
`git revert <commit>` per commit below, newest first; or `git revert 62e58dd..HEAD` as a range on this branch. No history was rewritten and nothing was pushed or merged.
