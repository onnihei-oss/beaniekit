# Section 4 report: Roundtable (S5)

Branch `bk2/workbench`. Built as lane S5 in its own worktree from 2026-11-24 03:25, merged by the owner at 8c7d294, gate finished 11:45. Run together with section 3. Nothing pushed.

## What was built
- One Roundtable screen with a **Classic | Table** switch. The mode follows the route, so the rail, ⌘K "Table" and the breadcrumb work as before. Classic opens first (DEFERRED 16) and hosts the unchanged `RoundtableView`.
- **Table** is a new view over the existing `TableController` and `RoundtableLibrary`; no engine file changed:
  - all nine engine stages in the stage bar, with four-letter labels when space is short;
  - six seats with model, role, state in words and each seat's own call cost; after a run the editor and auditor show the models the run used;
  - the table screen with the current stage, and "challenge round N of M" only when the run held one;
  - claims with the four real marks; disputes as notched coral panels;
  - a 300 pt result panel (an overlay with a scrim and a Close key below 1180 pt): budget as caps before and during a run, the receipt after, and run history with the question's first words;
  - run controls fixed above the scroll: Pause, Cancel run, Resume run ("Calls models again within the same caps"), Read the answer;
  - for a run that ended early, one line saying what stopped it, what was kept and what to do next.
- Reused unchanged: the approval and pause sheets (nothing is approved in code), popovers and the failure view.
- Not built (truth map): Findings, Plan, Prompt, Send to Work, a live spent figure, packet animation. The only loop is the stage-bar march on a stage that is working.

## Tests (merged tree, final)
| Suite | Result |
|---|---|
| Swift `bash scripts/build-mac.sh test` | 718 tests, 1 skipped, 0 failures (17 new for this section) |
| Python | 358 tests, 1 known error |
| Workbench UI `bash scripts/test-workbench-ui.sh` | 19 of 19 pass; this section's `WorkbenchRoundtableTests` 7 of 7 (switch, a run to the result with claims and receipt, pause sheet and resume, owner Pause/Resume/Cancel with the summary line, history with an older run read-only, Classic's fixture flow with approval and cancel, minimum window with the overlay panel) |

`TableControllerTests.testOwnerPauseStopsBeforeTheNextCallAndResumeFinishes` (existing) failed twice in the lane right after rebuilds and passed in every gate run (DEFERRED 19).

## Screenshots and review
`qa/bk2/s5/01–13`, from the final passing run (Table tests at 1400 × 920, minimum 980 × 752). Two review rounds: round 1 fixed the placeholder editor after a run, "waiting its turn" on a cancelled run, a cancel worded as a failed call, "No runs yet" during the first run, a buried answer, caps that read as spend, Resume not saying it calls models, and clipping at the minimum window; round 2 fixed "failed" on the seat a cancel cut off, "waiting" on a paused run's unreached seats and an editor label listing three models. Leftovers: DEFERRED 18, 22 and 23.

## Deferred (new)
Rows 16 to 19, 22 and 23. Decide row 16 (Classic or Table first) when convenient.

## Next: section 5
Section 5 builds S6 only if `docs/bk2/OWNER_CHOICES.md` says "S6: build"; today it says neither, so section 5 would record that and stop. Start line: `start section 5`.

## Undo
`git revert -m 1 8c7d294` reverts the S5 merge (after reverting 1562b3a and 4a7deed if they conflict). Never reset or clean.
