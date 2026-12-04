# Section 3 report: activity feed, Harri, Dashboard (S4)

Branch `bk2/workbench`. Built as lane S4 in its own worktree from 2026-11-24 03:25, merged by the owner at 9e05a71, gate finished 11:45. Run together with section 4 (see `SECTION_4_REPORT.md`). Nothing pushed.

## What was built
| Piece | Result |
|---|---|
| Butler dock move | `ButlerDock` moved out of `GuardianLabView.swift` into `BKButlerDock.swift` byte for byte (104eb4c) |
| Activity feed | `ActivityFeed` in Core: one read-only list over the existing stores (Table runs, Work attempts, checks and mutations, project tasks, Guardian copies and restores, the stored limit) plus live signals from the app. It never writes, starts, approves or restores anything |
| Harri | Rail card above Settings (sprite, one status line) and a Harri tab: Feed grouped as Needs you, Running, Failed or interrupted, Stopped by you, Saved not reviewed, Finished; Appearance hosts the existing Workshop view unchanged. Renamed by allow-list in Workbench text only |
| Dashboard | Counters (needs you, running, done today), queue with the notched needs-you card, today by hour, providers as stored facts ("CLI found", "no live gauge"), worth-knowing log; loading, empty, no-project and unreadable states |

## Truth rules kept
- A Table run has no time of its own. It is never counted in "done today" or "failed today"; the note says it is not counted, and the chart places it at its session's last save with a caption.
- A saved "running" record that nothing drives shows as interrupted, never running. The owner's own cancel is "stopped by you", not a failure.
- Needs you is only a pending request in this session or a paused Table run, and its card only opens the screen.
- No Keychain, network or model call; OpenRouter and Ollama are left out of the provider rows for that reason (DEFERRED 13).

## Tests (merged tree, final)
| Suite | Result |
|---|---|
| Swift `bash scripts/build-mac.sh test` | 718 tests, 1 skipped, 0 failures (10 new for this section) |
| Python `python3 -B -m unittest discover -s tests` | 358 tests, 1 known error |
| Workbench UI `bash scripts/test-workbench-ui.sh` | 19 of 19 pass; this section's `WorkbenchHarriTests` 4 of 4 (every dock function from Harri, a paused then finished Table run feeding Dashboard and Harri, the rail card following a pending approval and a live run, Dashboard at 980 × 752) |

## Screenshots and review
`qa/bk2/s4/01–10`, from the final passing run, at 1280 × 800 and the minimum 980 × 752. Two fresh-subagent review rounds: round 1 fixed dishonest counters, a dead-end empty state, a stuck loading state, a pause card without time or next step, Work proposals counted as done and a starving reload; round 2 fixed a cancel shown as a failure, queue slices that disagreed with the counters, a double period and 0 s wait entries.

## Deferred (new)
Rows 12 to 15, 21, 22 and 24 in `DEFERRED.md`. The two worth a look: the Butler dock and the hosted Workshop view still say "Butler" (shared with the classic shell), and Table runs cannot count toward "today" until runs store their own times.

## Owner actions
- Check Notes for stray Quick Notes from today (DEFERRED 21): earlier UI runs dragged a window corner that sat on your Quick Note hot corner.
- `git merge` stays denied for the agent by `.claude/settings.json` (DEFERRED 20).

## Undo
`git revert -m 1 9e05a71` reverts the S4 merge as one commit (after reverting the later fix commits 1562b3a and 4a7deed if they conflict). Never reset or clean.
