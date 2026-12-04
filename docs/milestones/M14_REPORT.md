# M14 report: follow-ups after M13

Branch `m14-fixes`, from `bk2/workbench` at `6b35e71` (v0.13.0). Dates: 2026-12-01 to 2026-12-02. Built from the owner's answers of 2026-12-01 and Claude's picks, recorded in `docs/DECISIONS_AND_OPEN_QUESTIONS.md` ("Owner decisions after M13").

**Status:** merged into `bk2/workbench` together with M15 and tagged `v0.14.0` (2026-12-04). When this report was first written, the UI suites could not run: the Mac's screen had locked overnight. They ran in M15 on an unlocked screen; see `M15_REPORT.md` for the results and the test fixes.

## What changes for the owner

- **Quit with unsaved Roundtable edits** asks "Save changes to the Roundtable session before quitting?" with Save (default), Don't Save and Cancel. Before, the edits were dropped silently. The run dialog (Keep running / Stop run and quit) still comes first. A failed save cancels the quit and shows the error.
- **Engine drift banner.** `scripts/make-dev-app.sh` writes the build commit into the app. At launch, if the checkout's HEAD is a different commit, a dismissible banner says the app is older than the checkout's engines (reinstall with `bash scripts/install-app.sh`).
- **Table with code context:**
  - The audit reply bound is 12,000 bytes with code context (4,000 without), and the audit asks for one-line findings citing `<file>:<line>`. In M13 the audit paused on the 4,000-byte bound; both M14 live runs finished without a pause.
  - The file recheck before a new run happens off the main thread. Only a change to a file sent in full stops the run; a change to a file seen only in the project map is noted on the run.
  - Local (Ollama) seats get a preflight warning per model when the prompt might not fit their window, instead of a refusal.
  - Subscription models record 200,000-token windows; existing registry files are updated in place.
  - **Project map:** over 32,000 bytes, every outline is trimmed (type declarations first) before any is dropped. On `Sources/BeanieKitCore` (96 files) every file now keeps an outline; before, 50 had only their path, including the largest.
- **Preflight is an honest worst case.** The worst case counts one repair per call (as the engine allows), the audit call the plan counts even when the engine skips it, and the challenge and fix calls in the message figures. The run cap and the 30% guard warn on the worst case too. An OpenRouter seat with no known price is named, and the summary says so. Lines are per provider and model.
- **Turn workers** (from the live review, each claim checked against the code first):
  - An OpenRouter key check that hits a rate limit, a server error, a network error or an oversized reply keeps that code. Before, every one of them said "sign-in rejected".
  - A version-1 subscription reply over its bound reports `outputLimit`, not `requestRejected`.
  - A failed checkpoint write after a billed OpenRouter reply keeps the usage on the failure.
  - The subscription worker no longer guesses a sign-in failure from the word "auth" in an error message.
- **Storage Guardian Undo after an interrupted cleanup.** If the app was killed after the journal said "trashing" but before the file left staging, Undo skipped that file. Undo now sees the file still in staging, checks it against its recorded proof, and brings it home. This was the "flaky" two-thousand-file test; it passed 30 of 30 alone after the fix, and a new test covers both crash windows.

## Live runs (approved: up to 3, cheap models, subscriptions only, $0 OpenRouter)

Evidence: `qa/live-evidence/m14-live-*` (setup, briefs, console, run JSON). Seats: `claude-haiku-5-5` (drafter, fixed editor) and `gpt-6-luna` (drafter, auditor). Budget files capped each run at 7 Claude and 7 Codex calls and $0 OpenRouter.

| Run | Code context | Calls | Tokens | Cost | Time | Audit |
|---|---|---|---|---|---|---|
| 1: review the turn workers | folder `roundtable/`, map of 34 files + `team_turn.py`, `api_turn.py` in full, 43,581 bytes | 7 (Claude 4, Codex 3) | 313,231 | $0 | 344 s | 2.7 KB, no pause; fix pass ran |
| 2: review `TablePreflight.swift` | folder `Sources/BeanieKitCore`, map of 96 files + 1 in full, 45,061 bytes | 9 (Claude 6, Codex 3) | 325,320 | $0 | 379 s | 1.8 KB, no pause; fix pass ran |

- Before run 1, two attempts were refused with no model call: the setup's call limit (10) was below the worst case (14), and the budget file lacked its counter fields.
- Each run's claims were checked against the code by an agent before anything changed. Run 1: four confirmed defects fixed (listed above); other confirmed or partly right claims were left because they need provider docs or a change to the Swift contract (listed under Open); one claim was wrong. Run 2: six confirmed and fixed, two partly right (one fixed in the worst case), one wrong (by design: local calls cost no messages).
- The auditor (Luna) once flagged the edited review as "not a JSON object", which it was never asked to be. Weak-model noise; the fix pass ignored it.
- The third approved run ran on the final M15 build (see `M15_REPORT.md`).

## Tests

| Check | Command | Result |
|---|---|---|
| Unit tests | `swift test` | 811 tests, 1 skipped, 0 failures |
| Python and checks | `bash scripts/verify.sh` | exit 0 (450 Python tests) |
| Guardian kill test, alone | loop of `test_two_thousand_selected_files_survive_a_killed_apply_and_undo_all` | 30/30 |
| UI suites | `caffeinate -dimsu bash scripts/test-<suite>-ui.sh` | run in M15 (see `M15_REPORT.md`) |

New unit tests: `TableM14Tests.swift` (14), `QuitAndDriftTests.swift`, `TablePreflightWorstCaseTests.swift` (6), map-trim tests in `TableCodeContextTests.swift`, the crash-window test in `tests/test_storage_batch.py`, and worker tests in `tests/test_api_turn.py` and `tests/test_team_turn_argv.py`.

## Open

- **UI gate:** done in M15.
- **Classic shell removal:** done in M15.
- **Polish slice:** done in M15.
- Left from the live reviews, needing provider docs or a contract change: Codex model identity isn't checked (the CLI doesn't report it), the subscription failure line has no usage fields, `content_filter` replies are accepted, the meaning of HTTP 403, and typed errors from `live_service.parse_reply`.
- The native Trash helper picks its own Trash path, so a kill between its move and Guardian's receipt still can't be undone automatically. The file is in the Trash and can be put back by hand.
