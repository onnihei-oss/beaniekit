# Changelog

Each merged milestone gets an entry and a `v0.<N>.0` tag on its merge commit.

## v0.14.0 — M14 and M15: follow-ups, Workbench only, polish (2026-12-04)

M14 (follow-ups after M13; details in `docs/milestones/M14_REPORT.md`):

- **Quit with unsaved Roundtable edits** asks to save first: Save (default), Don't Save, Cancel. Before, the edits were dropped.
- **Engine drift banner** when the installed app is older than the checkout's engines (reinstall with `bash scripts/install-app.sh`).
- **Table with code context:** the file recheck runs off the main thread, and only a change to a file sent in full stops a run. Local seats get a warning instead of a refusal. Subscription models record 200,000-token windows. Over 32,000 bytes, the project map trims every outline before it drops any.
- **Preflight shows the honest worst case:** repairs, the audit and the fix pass, per provider and model, plus unpriced OpenRouter seats.
- **Turn workers** keep the real failure code: OpenRouter key checks, reply over its bound, a failed checkpoint after a billed reply. The worker no longer guesses "sign-in" from the word "auth".
- **Guardian Undo after an interrupted cleanup** brings back a file left in staging (the old "flaky" two-thousand-file test).
- Two live Table runs on cheap subscription models ($0) reviewed the turn workers and the preflight; the confirmed defects are fixed.

M15 (details in `docs/milestones/M15_REPORT.md`):

- **The Classic shell is removed.** The Workbench is the only window. The Roundtable's Classic | Table view switch stays.
- **Type (V1).** No text under 12 pt and no monospaced sentences. Text is Atkinson Hyperlegible 12/14/20; Atkinson Mono only for code, hashes, paths and caps labels; pixel type only for page titles. Storage review and Folders text is 12 pt too (own commit).
- **Page header (V9).** Every Workbench rail screen has a pinned pixel title (`bk.page.title`) and the same 20 pt inset. Harri no longer shows a sprite in its header.
- **Work (V4).** The view switch moved into the header: Project tasks | One-file history, with the website check as a small key. Identifiers `work.multi`, `work.legacy` and `work.website` are unchanged.
- **Colours (V6).** Amber and red error text now use the state tokens: failed is red, needs you is amber. `.foregroundStyle(.secondary)` is the token Ink 2.
- **Harri › Appearance** uses the Workbench palette (twelve colours), the Workbench brief and theme id `workbench-v1`; kits saved as `workshop-v1` stay listed.
- **Saved Appearance jobs need preparing again.** `UIWorkerCandidateSurface.swift` and `UIWorkerDesign.swift` changed (type scale, palette, preview copy), so their recorded hashes no longer match. Open the job and prepare it again before building.
- A lint test (`tests/test_type_lint.py`) keeps small text, system text styles and `.orange`/`.red` out of the app sources.
- Guardian's switch segments have identifiers (`guardian.tab.review`, `guardian.tab.archive`, `guardian.tab.lab`).
- **Merged with v0.13.1:** both lines raised the code-context audit reply to 12,000 bytes. The general `replyLimit(hasContext:)` design is kept, plus M14's fix-pass allowance and citation rule.
- For the new lint gate: `TablePayloads.swift` and `TableControllerSupportTypes.swift` are split out, and two long functions are broken up. No behaviour change.
- All UI scripts share one lock (`scripts/ui_suite_lock.sh`), so suites from two worktrees no longer drive the mouse at once.
- Third live run (cheap models, $0) on the merged reply limits: no defect; checked in the code.
- Tests:
  - `swift test`: 813 tests, 1 skipped, 0 failures.
  - `verify.sh`: exit 0, 453 Python tests.
  - `scripts/check --fast`: PASS.
  - Every offline UI suite passes, run alone: Workbench 22, native 19 (1 skipped), creative 48 (6 skipped), auto-team 2, the five Guardian suites, archive plans, local history and UI worker.
  - The worker preview needs an approved live candidate, so it did not run.

## v0.13.1 — A longer audit reply when code is shared (2026-12-02)

- With code context the audit may reply with up to 12,000 bytes instead of 4,000, since findings that cite `file:line` run longer. The M13 live audit paused on the 4,000-byte cap. Runs without code keep 4,000.
- The audit prompt now states the reply limit ("Keep the whole reply under 4,000 bytes", or 12,000 with code).
- OpenRouter audits with code get 4,000 output tokens instead of 3,000, so the longer reply is not cut off. The cost reservation uses the same bound.
- The fix prompt's size estimate already allowed 12,000 bytes for findings; it now names that value as the audit's code-context cap.
- Tests: `swift test` 782 tests, 1 skipped, 0 failures; `verify.sh` exit 0 (445 Python tests). The UI suites were not rerun: no app code changed.

## v0.13.0 — M13: code context for the Table (2026-12-01)

- On the Table, under the question: **Add code context…** (pick up to 8 files, 24,000 bytes) and **Add project folder…** (the whole project in full up to 64,000 bytes; otherwise a project map of every file with outline lines, plus the files you tick in full).
- Seats stay text-only. The app reads the files itself and shows the exact numbered text before you use it, with a search field, what was left out and why (links, hidden and build folders, binaries, files over 128 KB, the advisory secret check), who receives it (zero-data-retention status, China warning), the size and token estimate, and where prompts are kept.
- Every call carries the same text: draft, review, challenge, rebuttal, edit, audit, fix and repairs. Resume and fork reuse the text stored with the run and never reread the files; a file changed before a new run stops it before any call.
- With code context, prompts may use 200,000 bytes when every seat has a 200k-token window (the plan said folder context only; see the report). Local seats take picked files only, up to 8,000 bytes.
- The result lists the shared files with line ranges and SHA-256, and a confirmed decision records them.
- Fixed: quoted source in the Work path's question could plant charter constraints.
- `roundtable-live code-pack` writes the exact pack without any model call; `run --code-folder` uses it.
- One live Table run on the subscriptions (Claude Opus and Codex GPT-6.2 Sol, $0 OpenRouter), folder mode on `roundtable/`: 6 calls with a 43 KB pack. The audit paused on its 4 KB reply bound, and the run finished after dropping the auditor. The review cited the code 106 times and found a real bug in this change (the OpenRouter worker's stdin bound), which is fixed.
- Tests: `swift test` 781 tests, 1 skipped, 0 failures; `verify.sh` exit 0 (445 Python tests). UI suites run alone: Workbench 25/0, native 19 (1 skipped)/0 on its second full run (the first had a window-position failure in a Classic test, which passed alone).

Details: `docs/milestones/M13_REPORT.md`.

## v0.12.0 — M12: the owner's M11 decisions (2026-12-01)

- Quitting during a Roundtable or Table run asks first: Keep running (default) or Stop run and quit.
- The Mac doesn't go to sleep on its own while a run is going.
- In the Workbench the Workshop screen is called "Appearance" everywhere (breadcrumb, title, Workspace menu, window title, Harri's dock line).
- The remaining M11 decisions are recorded in the decision record, with Claude's picks where the owner left them open.
- Tests: `swift test` 757 tests, 1 skipped, 0 failures. UI suites run alone: Workbench 23/0, native 19 (1 skipped)/0, auto team 2/0, creative 48 (6 skipped)/0. The mid-run quit tests now answer the dialog: Keep running first, then Stop run and quit.

## v0.11.1 — Creative tests 39 and 56 pass in the full run (2026-12-01)

- Each creative test starts at the default 1280 × 860 window. macOS kept the size that tests 19 and 54 shrank the window to, and at that size a sheet covered the Appearance brief in test 39.
- Test 56 clicks "Choose source file…" where it is drawn, after scrolling the patch view to the top. In a full run XCTest read the button as not hittable while on screen, so the scroll helper went past it and the click landed on the Work header.
- Full creative chain: 48 tests, 6 skipped (seed tests 41–46, by design), 0 failures. Test code only; the app is unchanged.

## v0.11.0 — M11: ready for daily use (2026-12-01)

- A readiness review (five independent reviewers, then an adversarial pass) became `docs/milestones/M11_READINESS_CHECKLIST.md`; its items are done, apart from the owner's acceptance run (A1) and the decisions listed there.
- Install: `just install` checks the new bundle before it moves the old one to the Trash, refuses to run in a worktree, and prints the version.
- Docs: README and START_HERE describe daily use, troubleshooting and a full backup. The old v1.x text moved to `docs/HISTORY.md`.
- Table: interrupted runs say their last call may already be billed and light the rail; a refused start keeps the run on screen; seats lock during a run; a decided result can create a Work task; save notices show short paths.
- Elsewhere: "BeanieKit folder not found" offers Choose folder…, Harri's feed has "Show 20 more", the dock and ⌘K say "Appearance", and cancelling the Appearance worker reads back as "Stopped".
- Live evidence: two Table runs on the subscriptions (one complete, one paused at a usage limit and resumed), $0 OpenRouter.

Details: `docs/milestones/M11_REPORT.md`.

## v0.10.0 — M10: the live Claude seat works (2026-11-30)

- The process sandbox lets the Claude CLI take its own sign-in renewal locks; a run that starts with an expired token no longer ends in exit 1. Settings, `~/.claude.json` and plugins stay read-only.
- The canary reports the HTTP status and the hours left on the sign-in. Two approved canary calls: the first showed the blocked lock, the second (after the fix) answered OK.

Details: `docs/milestones/M10_REPORT.md`.

## v0.9.2 — Settings in the Workbench style (2026-11-30)

- In the Workbench, Settings uses the app's segmented switch instead of the system-blue tab bar (owner's decision), square picker keys, a plain two-column form and Workbench text. The window keeps one size across sections. The classic shell keeps the system tabs.

## v0.9.1 — Table runs count in Done today (2026-11-30)

- The Dashboard's Done today counts finished Table runs by their session's last save (owner's decision); the hover note says how many were counted that way.

## v0.9.0 — M9: polish (2026-11-30)

- The Table screen holds still: the run strip has one height in every state, and each state has one primary key.
- Hosted screens use square Workbench keys, pickers and sheets; the classic shell keeps its system controls.
- Numbers agree: "3 drafters" under the chairs, clearer Dashboard wording, a chart legend that lists only what it draws.
- UI tests skip macOS window restore, and the classic-shell crash (three self-calling helpers) is fixed.

Details: `docs/milestones/M9_REPORT.md`.

## v0.6.0 — M6: one design language, part 1 (2026-11-30)

- The older screens share the Workbench palette: surfaces, ink and secondary text.
- Roundtable opens on the Table, with the table board as the screen's hero: pixel chairs, seat badges and a movable gavel.
- Harri is the only character in the app; the Butler portrait and name are gone from the UI.
- The Classic fields, the approval sheet, the Work note and the Guardian picker follow the Workbench look.

Details: `docs/milestones/M6_REPORT.md`.

## v0.8.0 — M8: CLI and engine launch hardening (2026-11-29)

- Every engine runs through `/usr/bin/python3` by absolute path, with `PYTHON*` variables and user site-packages ignored.
- Git runs in an owner's repository can't start its hooks or fsmonitor.
- OpenRouter never falls back to another model; the Codex sign-in check refuses API-key logins by name.
- Tested CLI versions with a notice in the seat picker, and a resume that rechecks every seat before any call.
- A one-call Claude canary (D16). Its one approved run found the live Claude call failing (exit 1); the cause is open.

Details: `docs/milestones/M8_REPORT.md`.

## v0.7.0 — M7: Mac notifications, phase 1 (2026-11-29)

- Opt-in Mac notifications for finished or failed runs, approvals waiting, finished cleanups and finished checks. All are off until switched on in Settings › Notifications.
- Notices use fixed words and counts only: no prompt, title, reply, path or file name.
- The first read after launch is a baseline, so opening the app never fires old notices.

Details: `docs/milestones/M7_REPORT.md`.

## v0.5.0 — M5: Studio hidden (2026-11-28)

- The empty Studio tab is gone from the rail until Studio is built (owner decision).
- `BEANIEKIT_KEEP_WORKSPACE=1` keeps a passing UI run's workspace and evidence.
- The flaky owner-pause test no longer depends on machine load.

Details: `docs/milestones/M5_REPORT.md`.

## v0.3.1 — M3b: temporary-file cleanup, designed and tested only (2026-11-28)

- `guardian/temp_cleanup.py`: a read-only planner for BeanieKit test leftovers, Claude session scratch, Codex work folders, Codex runtimes and caches, and build caches, with hold rules for anything that looks important.
- A permanent-delete function that runs only inside a marked test folder; no app button or command reaches it.
- `docs/TEMP_CLEANUP_SAFETY_CASE.md` for the owner's formal decision on real use (AGENTS rule 4).

Details: `docs/milestones/M3B_REPORT.md`.

## v0.3.0 — M3: Guardian finished, read-only first (2026-11-28)

- AGENTS rule 4 states the owner-approved Trash flow; the UI texts and docs that said removal was disabled next to it are fixed.
- Every project follows the same Guardian rules; no project is excluded by name.
- A cleanup has no 500-file limit: the selection lives in the recovery journal, and the app shows "Moved X of N" while it runs.
- Read-only "Folders in Code": caches, review output, checkpoints and project copies with sizes and reasons. Nothing moves.
- Sample lab and Diagnostics sit behind a Settings › Developer switch.
- A supervised scan of the owner's real folders found and fixed three scanner problems before release.

Details, commands and results: `docs/milestones/M3_REPORT.md`.

## v0.2.0 — M2: a real app on this Mac (2026-11-28)

- `bash scripts/make-dev-app.sh release` builds an optimized app signed with the "BeanieKit Dev" certificate, with the final bundle id `io.github.onnihei-oss.beaniekit` and an icon.
- A copy of the app outside the checkout, for example in `~/Applications`, finds the checkout it was built from, so its engines and `local-data/` still work.
- Data stays in the checkout's `local-data/` (owner decision). A session database is copied with `VACUUM INTO` to `backups/` before any schema migration.
- Unified logging under the bundle id, private by default. Engine runs log the tool name, status and exit code.
- The app's few settings are copied once from the old bundle id; the old ones are left in place.

Details, commands and results: `docs/milestones/M2_REPORT.md`.

## v0.1.0 — M1: green, honest test gate (2026-11-28)

- Storage review never opens the real home folders in a temporary or fixture workspace, and shows home paths as `~/`.
- `PACKAGE_MANIFEST.json` is generated from the files Git tracks. A test and `verify.sh` fail when it drifts.
- `verify.sh` passes again and checks every shell script.
- Every non-live UI suite passes except one creative test (test13, an app issue recorded as DEFERRED 35).
- The flaky Table pause test waits for its call instead of polling for 25 ms.

Details, commands and results: `docs/milestones/M1_REPORT.md`.
