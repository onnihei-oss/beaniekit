# M15 report: Workbench only, polish, and the M14 UI gate

Branch `m15` in the `m14` worktree, on top of `m14-fixes` (M14, see `M14_REPORT.md`). Dates: 2026-12-02 to 2026-12-04. Built from the owner's answers of 2026-12-01 ("Owner decisions after M13" in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`): remove the Classic shell once its suites pass on the Workbench, redo old Appearance jobs after the text fix, pixel page titles everywhere, up to three cheap live runs.

**Status:** merged into `bk2/workbench` with `--no-ff` and tagged `v0.14.0` (2026-12-04), together with M14. Every UI suite that runs offline passes. The owner's acceptance run A1 passed on 2026-12-04 (below). Fast-forwarding `main` and the private backup push are recorded in the decision record entry "Close-out of v0.14.0" (2026-12-04).

## What changes for the owner

- **One shell.** The Classic app shell is gone: `BKShellChoice`, `WorkbenchShell`, the `BEANIEKIT_SHELL` variable, the Settings › Developer "Window shell" picker, the Classic sidebar, toolbar and route header. The Workbench is the only window. The Roundtable's own Classic | Table view switch stays (it is a view of the Roundtable, not a shell).
- **Polish slice** (from a design spec, recorded in CHANGELOG):
  - No text under 12 pt and no monospaced sentences.
  - Every rail screen has a pinned pixel page title and the same 20 pt inset.
  - Work's view switch is in its header.
  - Error and attention text uses the state colours.
  - Harri › Appearance uses the Workbench palette. Saved Appearance jobs need preparing again, because the hash-locked worker files changed (approved 2026-12-01).
- **Guardian's switch** (Storage review | Archive plans | Sample lab) is a row of real buttons with identifiers `guardian.tab.review`, `guardian.tab.archive` and `guardian.tab.lab`.
- **Merged with v0.13.1.** `bk2/workbench` had its own 12,000-byte audit reply limit (v0.13.1) and the codebase health checks. Both lines are kept:
  - from v0.13.1: the per-payload `replyLimit(hasContext:)`, the stated limit in the audit prompt, and OpenRouter output tokens scaled to the reply limit;
  - from M14: the worst-case fix-prompt allowance and the one-line `<label>:<line>` citation rule.
- **The new SwiftLint gate** found M14 code over its limits:
  - The payload types and `TableJSON` moved to `TablePayloads.swift`.
  - The controller's value types moved to `TableControllerSupportTypes.swift`.
  - The preflight cost warnings and the folder walk's skip checks became their own functions.
  - No behaviour changed.

## UI suites

The suites had not run since M13. M15 converted them to the Workbench, then ran them on an unlocked screen, one at a time.

What failed, and the fix:

| Failure | Cause | Fix |
|---|---|---|
| Native Table tests could not find the run history | The history sits in the result panel, which is inline only from 1180 pt wide | The test widens the window |
| Auto-team quits | M14's Save prompt can appear on ⌘Q | The tests answer Don't Save; the old behaviour dropped edits silently |
| Run headings not found | Panel titles show in capitals, and XCTest misses any query whose string contains "·" | Match plain-text pieces of the heading |
| Guardian and archive suites | They clicked segmented-control radio buttons that the Workbench switch does not have | Click the new segment identifiers |
| Creative suite: 18 tests | Classic-only Dashboard Resume, Classic dock text, the old "Workshop" menu name and "The Roundtable" text, the Save prompt | Test-side fixes only, no app bug; replacements are listed in the `m15-creative` commit |
| `test-creative-ui.sh` | It patched the quit code by exact text, and M14 changed that code | Patterns updated |
| Two suites drove the mouse at once | Only the Workbench script took `/private/tmp/beaniekit-ui-suite.lock` | Every UI script now does (`scripts/ui_suite_lock.sh`) |

Checks that changed meaning because the Classic shell went:
- creative test20, the Classic Dashboard's Resume alert, now checks the unsaved-draft guard through Roundtable's Open saved… list;
- test23 stops a run with the title-bar key `bk.stopRoundtable` instead of `dashboard.stop`;
- tests 04 and 48 check the dock's one-line guidance, because the long text is now hover help;
- tests 10, 15, 16 and 70 check that the dock is at rest instead of "Ready when you are".

Final results. Each suite ran alone, on an unlocked screen, inside `caffeinate -dimsu`. The app build is the same for every suite: between `454ffe7` and `ef71242` only `AutoTeamScreenTests.swift` and `UIImprovementDiscussionTests.swift` changed.

| Suite | Commit | Result |
|---|---|---|
| guardian-copy | `454ffe7` | 3 tests, 0 failures |
| guardian-restore | `454ffe7` | 3 tests, 0 failures |
| guardian-failure | `454ffe7` | 3 tests, 0 failures |
| guardian-lab | `454ffe7` | 3 tests, 0 failures |
| guardian-batch | `454ffe7` | 1 test, 0 failures |
| archive-plans | `454ffe7` | 3 tests, 0 failures |
| local-history | `454ffe7` | 1 test, 0 failures |
| native | `454ffe7` | 19 tests, 1 skipped, 0 failures |
| auto-team | `ef71242` | 2 tests, 0 failures |
| workbench | `ef71242` | 22 tests, 0 failures |
| creative | `ef71242` | 48 tests, 6 skipped (the existing seeded-database baseline), 0 failures |
| ui-worker | `ef71242` | 1 test, 0 failures |
| ui-worker-preview | — | not run: it needs a candidate folder from an approved live Appearance run, as in every milestone since bk2 |

Earlier rounds in this milestone are void: one ran during the screen lock, one overlapped another suite before the shared lock existed, and one hit a leftover test app. The final round above is the evidence.

## Live run 3 (approved: up to 3, cheap models, subscriptions only, $0 OpenRouter)

Evidence: `qa/live-evidence/m15-live-3-*`.
- Same seats as M14: `claude-haiku-5-5` drafter and fixed editor, `gpt-6-luna` drafter and auditor.
- The brief: review `TablePayloads.swift` after the v0.13.1 merge for limit mismatches between request, parser, repair and fix pass.
- Folder `Sources/BeanieKitCore`: a map of 98 files plus `TablePayloads.swift` in full, 58,100 bytes.

| Calls | Tokens | Cost | Time | Notes |
|---|---|---|---|---|
| 8 (Claude 5, Codex 3) | 280,930 | $0 | 53 s + 168 s | Paused once at review; resumed with "continue without it" |

- **The pause.** With two drafters, each reviewer ranks only the other draft (label A). Haiku listed its own label B too, before and after the repair. The prompt says "Rank the labels A best first, each exactly once", so this was the model's mistake; the engine refused it correctly. Resuming dropped Haiku's review, and the run finished.
- **The central question: no defect.** The review left it unresolved because it saw callers only in the map. Checked in the code: `TableJSON.parse` has one caller (`TableEngine.call`), which uses the same limit for the request, the parse and the repair. That limit is 12,000 bytes with code and 4,000 without. The fix pass budgets `AuditPayload.maxContextReplyBytes`. The other findings are minor or by design (the raw cap counts fences; edit totals skip some fields under the 40 KB raw cap). Nothing was changed.
- The auditor (Luna) flagged scope and tagging style, not defects.

## Owner acceptance run A1 (2026-12-04, with the owner at the Mac)

Gate first, on `bk2/workbench` at `1084d2b`: `swift test` 813 tests, 1 skipped, 0 failures; `bash scripts/verify.sh` exit 0 (453 Python tests); `scripts/check --fast` PASS. UI suites not rerun (they passed on these commits, table above).

`bash scripts/install-app.sh` installed BeanieKit 0.14.0 at `~/Applications/BeanieKit.app` (the home folder's Applications, not `/Applications`), with signatures verified. The owner did each step; the run figures were read from `local-data/roundtable/sessions.sqlite` (read-only).

| Step | Result |
|---|---|
| 1. One live Table run | **Pass.** Run `20B6A719…`: complete, 5 calls (Haiku 2, Luna 3), all succeeded, 51,292 tokens, $0 |
| 2. ⌘Q shows the Save prompt | **Pass.** The prompt appeared; Save wrote the edit (session `53C30345…`, revision 2, 11:49:43). After relaunch the app showed a new empty session; the edit was there when opened through Open saved…. |
| 3. Pause | **Pass.** A second run (`F2736083…`) paused after its current call |
| 4. Quit | **Pass.** Quit cleanly; the run was saved as `paused` after 2 calls |
| 5. Reopen, Resume | **Pass.** Opened through Open saved…, resumed, finished: 5 calls, all succeeded, 50,135 tokens |
| 6. One notification | **Pass, by the owner's call.** No banner at first: every notification kind is off by default and none had been switched on. After the owner switched them on in Settings › Notifications and allowed macOS's prompt, a BeanieKit banner appeared, but not from a finished Table run, so the run-finished notice itself was not observed. |

## Tests

| Check | Command | Result |
|---|---|---|
| Unit tests | `swift test` | 813 tests, 1 skipped, 0 failures (at `454ffe7`) |
| Python and checks | `bash scripts/verify.sh` | exit 0, 453 Python tests (at `454ffe7`) |
| Health gate | `scripts/check --fast` | PASS (at `454ffe7`) |
| UI suites | `caffeinate -dimsu bash scripts/test-<suite>-ui.sh`, one at a time | see the table above |

## Open

- The teal and brass remap of the palette is the owner's call (`docs/bk2/DEFERRED.md` 22).
- Many views still carry a `bkHosted` branch whose non-hosted side is now unused. Removing it is a cleanup, not a behaviour change.
- Weak drafters (Haiku) can mis-rank in a two-seat review. A larger seat or three drafters avoids it; the engine already refuses the bad reply.
- From M14 and still open: Codex model identity, usage fields on subscription failures, `content_filter`, the meaning of HTTP 403, typed `parse_reply` errors, and the native Trash helper's kill window.
- The owner's acceptance run A1: done, passed (see above).
- From A1: the app doesn't reopen the last session at launch; a saved session is opened through Open saved…. Whether it should is the owner's call.
- From A1: the Table run-finished banner itself hasn't been seen yet; another BeanieKit banner was.
