# Roundtable v2 fix pass: progress

Branch `roundtable-v2`. Started 23 Nov 2026. Nothing pushed or merged.

## Owner decision: table placement (workstream D)
**Own sidebar screen** (owner, 23 Nov, session 1): a new "Table" entry in the sidebar with its own run history. The Classic Roundtable screen stays exactly as it is (the collapsed section moves out).

Other session-1 answers: signing = skip, ad-hoc is fine (script still prefers "BeanieKit Dev" when present); local measurement = run now.

## Current
- **Session 1 done** (23 Nov): workstream A accepted by the owner from the app, all four tables complete (Claude-only, Fast, Private, Balanced). Session 2 runs unattended from here.
- **Pass finished.** Final: Swift 683 / 1 skipped / 0 failures; Python 352 / 1 known error; native UI 19 ran, 18 pass, test11 skipped, 0 failures. Report: `docs/roundtable/FIX_REPORT.md`.
- Next step to resume from: nothing pending in this pass. Owner: a live table to exercise session-2 changes; optionally create the "BeanieKit Dev" signing identity. The last agent worktree (agent-aecfae2c61af08688, all commits applied) is lock-held by the harness; remove it at the end.
- Queued for workstream C (owner feedback): show money in euros (ECB daily reference rate, cached with the registry; accounting and caps stay in USD because OpenRouter bills in USD) and show sub-cent amounts with 4 decimals instead of "<$0.01".

## Done
| Step | Commit | Notes |
|---|---|---|
| Step 0 research | f456f83 | `FIX_RESEARCH.md`. Diagnosed without the owner's block: ran it myself (binaries, sandboxed auth per binary from Terminal and from an `open`-launched applet, Ollama status/tags/ps, crash reports, memory). |
| A1 Claude auth root cause + fix | f456f83 | `clean_environment()` sets USER/LOGNAME from the real account. Cause: M2 gate fix 1c32c1d cut the worker env to PATH+HOME; Claude then reports signed out. Test `test_environment_always_names_the_real_account`. End-to-end auth check under a HOME-only env passes. |

| A7 core: memory-fit rule, unload-if-can't-share, local seats grouped by model | 9612000 | `LocalMemoryFit.swift`; build's free+inactive ≥ weights+6 GiB rule removed (it refused the 35b almost always) |
| A3 signing in make-dev-app.sh (+ roundtable-live) | 67c93a6 | ad-hoc with warning on this Mac (no identity, owner chose to skip) |
| A4 Connect OpenRouter | 67c93a6 | `OpenRouterKeyStore` + `OpenRouterConnectSheet`; replace needs confirmation |
| A2 Claude discovery probe, A5 readiness retry + reasons + Check again, A7 picker notes, approval memory line, fit-aware Private preset | (cherry-pick of implementer 07d95c5) | Swift 658 / 1 skipped / 0 failures; Python 351 / 1 known error |
| Same family switch (owner request during acceptance) | (this commit) | `TableController.sameFamily`, off by default; on: allowSameFamily, distinct lenses auto-assigned (owner can change, duplicates flagged), fixed editor, no challenge; approval line; blocked reason names the switch; recommended picks rank unseated families first. Swift 660 / 0 failures |
| A6 crash reports | n/a | none for BeanieKit or roundtable-live |

## Local measurements (23 Nov, Ollama 0.40.17, MLX runner, 32 GiB Mac, Metal working set 24.96 GiB)
| Model | File | num_ctx | /api/ps size | Wired growth | Load | Output speed |
|---|---|---|---|---|---|---|
| qwen3.5:9b | 7.11 GiB | 8,192 | 7.25 GiB (ctx 8192) | +7.7 GiB | 5.2 s | 37.9 tok/s |
| qwen3.5:9b | 7.11 GiB | 16,384 | 7.25 GiB (ctx 16384) | +7.7 GiB | 3.7 s | 37.6 tok/s |
| gemma4:26b | 15.04 GiB | 8,192 | 15.08 GiB | +16.3 GiB | 8.9 s | 43.3 tok/s |
| qwen3.5:35b (nvfp4) | 20.4 GiB | 8,192 | 20.52 GiB | +21.0 GiB (6.1 GiB pushed to swap) | 15.3 s | 52.0 tok/s |
MLX honoured the requested num_ctx on a fresh load (`context_length` in /api/ps). Each model fits alone; no pair fits together under the 25 GiB limit, so local seats run one model at a time.

## Session 2 (unattended)
| Step | Commit | Notes |
|---|---|---|
| B engine: every seat failure pauses (auth, quota, unavailable, timeout, invalid reply after repair, provider errors); request errors and the CLI budget still fail; role-aware "continue without it" (drafter: one other drafter + another editor; editor/auditor: only that role, drafts kept); one draft left skips review and becomes the spine; Codex reset time parsed (timestamp only) into `TablePause.resetsAt`; editor-pool follows drafter swaps; lenient spine labels | (B commit) | tests: auth + timeout at call 1 pause, keep the other draft, complete after continue-without-it; invalid reply after repair same; request errors fail; editor/auditor role drops; reset-time parsing (Python + Swift) |
| C messages + euros (implementer ed2c4c1, cherry-picked) | (cherry-pick) | `TableFailureText` (22 codes, coverage test reads Swift + Python sources), `TableFailureView` with Details disclosure, receipt FAILED CALLS section; `TableMoney`/`EuroRate`, ECB daily rate cached in registry meta, € first with $ in brackets, sub-cent amounts with 4 decimals |
| B preflight: subscription limits remembered (`TableQuotaStore`), out-of-quota models greyed with the reset time, subscription lines + tier substitutes in the approval sheet | (this commit) | Swift 676 / 1 skipped / 0 failures; Python 352 / 1 known error |
| Owner Pause: engine flag checked before each call, `TableController.requestPause()`, Pause button, owner-pause Resume, failure text | b7d59fe | test: pause mid-run, in-flight calls kept, resume completes without redoing finished calls |
| D: Table sidebar screen (`TableScreen.swift`, `.table` destination after Roundtable), brief editor + session controls, run history newest first with reopen (`show(runID:)`, older runs read-only), "The limit resets at" line in the pause sheet; Roundtable keeps a one-line link; native test14/15 moved to the new screen, test16 history | cherry-pick of ui-builder 0bbb57e | Swift 678 / 0 failures; native full run (builder): 00-07, 13-16 pass; 08 failed at openFixture (known flake); 09-12 baseline |
| E native: robust `openFixture` (both suites: wait hittable, retry, scroll the lazy list until the row exists), test09/10/12 fixed (clipped "Local AI readiness…" button: `revealOnRoundtable`), test11 skips by design (needs a local-only Ollama daemon), new test17 pause-on-failure, test18 seat-picker reasons; `.reason` ids on blocked picker rows | cherry-picks of b069293, c7de509, 73fb050, e06828c | **two full native runs back to back: 18 / 19 pass, test11 skipped, 0 failures** (test00 and test08 passed both times) |
| Fable review (once, whole pass c0983dc..HEAD): 0 blockers, 8 should-fix, 5 notes | n/a | all 8 should-fix fixed, notes 9, 10, 12, 13 fixed; note 11 kept by design (see choices) |
| Review fixes: (1) `usageUnknown` stops the run (usage unknown state, Resume offered), never a pause; (2) limits booked to the failed call's provider and cleared only by a later success; (3) a remembered limit is a warning ("You can still seat it"), substitutes skip limited providers; (4) same-day Codex reset "try again at 5:05 PM"; (5) "Check again" for the Claude sign-in; (6) run-failing codes point at Resume run, which failed runs now offer; (7) Private one-model fallback gets lenses and turns the Same family switch on; (8) key replace reports "old key removed, new not saved"; notes: receipt text for interrupted calls, fixed editor never follows a drafter swap, owner pause requested before the engine starts is kept and never interrupts a repair pass, controller refuses to resume older runs, persisted Claude path only if it is a known install place | (review-fix commit) | Swift 683 / 1 skipped / 0 failures; Python 352 / 1 known error |
| E cleanup: 11 agent worktrees removed (9 from the build + 2 from this pass) and their `worktree-agent-*` branches deleted | n/a | every commit confirmed on roundtable-v2 first (`git cherry`; 3 conflict-resolved cherry-picks matched by subject: 1db3158, 7e69f2e, 70304c5) |

## Diagnostics (23 Nov)
- Claude binaries: `/opt/homebrew/bin/claude` → 2.1.330 (picked); VS Code extension 2.1.325/326/327. No `~/.local/bin/claude`. All Anthropic-signed, same identifier/team.
- Auth (sandboxed, full env): all pass (max, claude.ai, firstParty). Without USER or LOGNAME: `loggedIn false, authMethod none`, exit 1.
- Ollama 0.40.17, cloud disabled (server.json `disable_ollama_cloud: true`). Models: qwen3.5:35b 20.4 GiB nvfp4, gemma4:26b 15.0 GiB, qwen3.5:9b 7.1 GiB, all safetensors/MLX. Nothing loaded.
- Crash reports for BeanieKit/roundtable-live: none.
- Memory: 32 GiB; ~10–11 GiB free+inactive, 7.3 GiB in compressor at the time.
- Code-signing identities: 0.

## Live budget (pass total: OpenRouter stop $1.00 / cap $1.50, Claude 20, Codex 0)
| OpenRouter $ | Claude calls | Codex calls | Ollama calls |
|---|---|---|---|
| 0.0659 | 10 | 1 attempt (refused: usage limit, no usage) | 6 (Private) |

`auth status` checks are not model calls and are not counted.

## Acceptance (from the app, owner watching)
Runs read from `local-data/roundtable/sessions.sqlite` (`roundtable_table_runs`).
| # | Table | Run | Result |
|---|---|---|---|
| (pre-fix) | Fast-style: Claude Haiku + qwen3.5:9b, Sonnet editor | rowid 11 | failed at the Claude auth check, 0.3 s, "exit 1; reply present, diagnostics empty": the owner's original report, from before f456f83 |
| (attempt) | Fast preset with GPT-6.2 Sol (not swapped) + DeepSeek V4.1 Flash | rowid 12 | **first live OpenRouter call**: DeepSeek draft succeeded, 361 in / 2,803 out tokens, 24.0 s, $0.00173595. Sol: Codex usage limit, 43 s, run paused (quotaOrBilling), drafts kept. Left paused. |
| 1 | Claude-only, Same family on: Sonnet (Skeptic lens) + Haiku (Builder lens), Sonnet fixed editor, no auditor | rowid 13 | **complete**, 5 Claude calls, all succeeded: drafts 20.2 s / 14.3 s, reviews 5.1 s / 6.0 s, edit 31.9 s (5,470 in / 5,053 out). 2 margin notes, 9 claim marks. Owner: "worked fine". Two drafters, not three. |
| 2 | Fast: Meta Muse Ember (swapped in for Sol) + DeepSeek V4.1 Flash, Sonnet fixed editor | rowid 14 | **complete**, 4 OpenRouter calls + 1 Claude: drafts 13.6 s / 14.2 s, reviews 3.2 s / 4.8 s, edit 29.3 s. OpenRouter **$0.00451158** (receipt $0.0045). Owner: "ran very fast". openrouter.ai shows **$0.01** for the day = run 12 $0.0017 + run 14 $0.0045 = $0.0062, rounded to cents: consistent. Owner: the app's "0.01" is not accurate (preflight `money()` rounds sub-cent amounts to "<$0.01"/"$0.01"); **owner prefers euros**. |
| 3 | Private: qwen3.5:35b + gemma4:26b, 35b fixed editor | rowid 15 | **complete**, 6 local calls, one model at a time (owner watched), nothing resident afterwards. Drafts 35b 47.8 s (cold load ~15 s) / 26b 27.9 s; reviews 20.0 s / 11.6 s; edit 35b 47.2 s **invalid** (`"spine": "DRAFT A"` instead of `A`) → repair 30.4 s ok. 185 s total. Limits tightened from 300 s/call, 60 min to **180 s/call, 30 min** (worst case ~95 s/call). To do in B: accept "Draft A"-style spine labels as the label they name. |
| 4 | Balanced: Claude Opus + Meta Muse Ember (swapped in for Sol) + Kimi K3.1 Pro; editor pool Opus / **Sol** / Kimi; Gemini 4 Hydrogen auditor | rowid 16 | **complete**, 10 calls (4 Claude, 6 OpenRouter): drafts Opus 30.7 s / Ember 11.8 s / Kimi 39.4 s; reviews 16.2 / 8.8 / 4.4 s; **challenge ran** (Opus vs Kimi, 8.0 / 5.3 s); Opus edit 57.5 s (10,013 in / 7,028 out); Gemini audit 5.3 s, no fix. OpenRouter **$0.059743**. Owner: "it works too". **Bug found**: swapping the Sol drafter left `gpt-6.2-sol` in the editor pool (the preset derives the pool from the drafters); had the rule picked Sol, Codex's usage limit would have paused the run. Fix in B. |


## Test counts (start of pass, from BUILD_REPORT)
Swift 633 / 1 skipped / 0 failures; Python 345 / 1 known Guardian error; native UI 16: 00–07, 13, 15 pass, 09–12 fail, 08 flaky, 14 passes alone.

## Builder choices to review
13. Review note 11 kept: `makeRoom` unloads every other resident Ollama model (including ones another app loaded) when they cannot share memory with the table's model. Owner asked for one large model at a time; the cost to the other app is a reload.
14. Failed runs now offer "Resume run" (finished work kept), so request errors are recoverable without a new table.
11. The new `.table` destination needed one help-text line in the Butler dock's exhaustive `switch` (`GuardianLabView.swift`, no behaviour change) and destination/glyph counts in two tests raised by one. Nothing else in Guardian or Butler was touched.
12. The Table screen has its own copy of the saved-sessions sheet rather than a shared extraction, so the Classic Roundtable screen stays unchanged. Both screens show the same session (one `RoundtableLibrary`).
6. Pause on every seat failure except `requestRejected`, `notApproved`, `configurationRejected` (our own request is wrong) and `buildBudget` (the CLI's locked budget file, our own limit). Tool-boundary and refusal replies now pause too: the reply is still rejected, and the owner decides whether to retry or swap.
7. "Continue without it" for a two-drafter table leaves one draft: review and challenge are skipped and that draft is the spine, so the editor polishes one draft. Recorded in the receipt.
8. Subscription limits are remembered in the app's preferences (`roundtable.quota.<provider>`): with a reset time until then, without one for an hour; a later successful call clears it. Only Codex reports a parseable reset time today; Claude's limit text isn't captured (no sample to build a parser from).
9. Tier substitutes pick the closest available model (same provider first, then nearest strength), never China-hosted for a seat that wasn't, never a family another drafter holds unless Same family is on.
10. Euros: accounting, caps and budget files stay in USD (OpenRouter bills in USD); display only. ECB daily reference rate, refreshed weekly, last rate kept on failure.
5. Same family on: no challenge round (the gavel's point is an independent family) and lens distinctness is checked by the controller, not `TableSetup.validate`, so benchmark table arms that set allowSameFamily without lenses keep validating. Recommended picks rank families no other drafter holds first, with the switch on or off.
2. The table client still calls `LiveExecutables.discover()`; discovery persists the signed-in path and `discover()` returns it first, so the client uses the probed path without changing the client closure's shape.
3. Ollama reachable but `/api/status` unreadable counts as cloud on (fail closed), so local seats stay blocked until the status answers.
4. Private preset with a memory fit: qwen3.5:35b, gemma4:26b, qwen3.5:9b in that order, keeping only models that fit alone, two families if possible, else one model as two lenses.
1. No token route (CLAUDE_CODE_OAUTH_TOKEN): not needed after the env fix, and token mode reportedly shows `authMethod: oauth_token`, which check_auth rejects by design.
