# Roundtable v2 fix pass: report

Branch `roundtable-v2`, from c0983dc (end of the build) to the last commit of this pass. 23 Nov 2026. Nothing pushed or merged.
Session 1 (workstream A) ran with the owner at the Mac; session 2 (B to E, review, this report) ran unattended. The step log is
`docs/roundtable/FIX_PROGRESS.md`; the research behind the decisions is `docs/roundtable/FIX_RESEARCH.md`.

## In short

- **Claude seats work from the app again.** The cause was not the Keychain or a stale binary: a build-time hardening fix
  (1c32c1d) stripped USER and LOGNAME from the worker, and Claude Code then reports "signed out". Fixed in one place.
- **OpenRouter works.** The first OpenRouter calls ever made by BeanieKit ran in this pass, saved through the new in-app
  "Connect OpenRouter". Receipts match OpenRouter's own figure.
- **Local models work on this 32 GB Mac**, one at a time, with a memory rule measured on this Mac instead of guessed.
- **A failing seat no longer ends a run.** It pauses with the finished work kept: wait, continue without it, or swap.
- **Every failure says what happened and what to do**, with the technical text one click away. Money shows in euros.
- **The table has its own screen** with a history of every run in the session, and a Pause button.
- All four acceptance tables (Claude-only, Fast, Private, Balanced) completed from the app with the owner watching.

## What changed, per workstream

### A. Live paths from inside the app (session 1, accepted by the owner)
| Item | What was done |
|---|---|
| Claude auth | `live_service.clean_environment()` sets USER and LOGNAME from the real account (never from the parent). Reproduced the owner's exact symptom ("exit 1, reply present") with a HOME-only env and confirmed the fix under the app's sandbox profile from a Finder-style launch. |
| Claude discovery | `roundtable/claude_probe.py` + `ClaudeDiscovery`: each candidate CLI is probed with the same sandboxed `auth status`, the first signed-in one is kept, remembered and shown in the seat picker ("Claude CLI: /opt/homebrew/bin/claude"). If none passes, the picker lists what was found and the exact `auth login` command. "Check again" re-probes. No token route: not needed, and token mode reports `authMethod: oauth_token`, which the safety check rejects by design. |
| Signing | `make-dev-app.sh` signs the app and `roundtable-live` with the "BeanieKit Dev" identity when present, ad-hoc with a printed warning otherwise (the owner chose ad-hoc for now). |
| Connect OpenRouter | A secure field in the app saves the key to the Keychain (the app creates the item, so it is on its access list). Replacing a saved key needs confirmation. The key is validated, never shown, logged or read back. |
| Local readiness | Retries with backoff while Ollama doesn't answer, a "Check again" button, and three distinct reasons: not reachable, cloud features on (names the setting), not installed (`ollama pull <name>`). |
| Local memory | Measured on this Mac (table below). New `LocalMemoryFit`: a model may load when it fits under Metal's per-app limit (24.96 GiB here) and RAM minus 6 GiB; a model that fits but needs more than is free now gets a warning, not a block. `num_ctx` is fixed per Mac (16,384 here). Other loaded models are unloaded first unless they fit together. Local seats run grouped by model. The Private preset picks models that fit (35b + 26b here, one at a time) and the approval sheet says which models load and how much memory they need. Private limits tightened from measurements to 180 s per call, 30 min per run. |
| Crash reports | None for BeanieKit or `roundtable-live`. |
| Same family switch (owner request) | Off by default. On: drafters may share a family, each gets a different lens (auto-assigned, changeable), one fixed editor, no challenge; the approval sheet says "Same-family table: less independent, lenses provide the variety." |

Local measurements (Ollama 0.40.17, MLX runner): qwen3.5:9b +7.7 GiB, loads in 4 to 5 s, 38 tokens/s; gemma4:26b +16.3 GiB,
9 s, 43 tokens/s; qwen3.5:35b +21.0 GiB, 15 s, 52 tokens/s (and pushed 6 GiB of other apps to swap). MLX honoured the
requested `num_ctx` on a fresh load. No pair of the three fits together under the limit.

### B. Failures cost nothing
- Every seat failure pauses with finished work kept: auth, quota, unavailable, timeout, invalid reply after its one repair,
  provider errors. Only errors in our own request (`requestRejected`, `notApproved`, `configurationRejected`), the CLI's
  budget file (`buildBudget`) and a billed reply without a cost (`usageUnknown`, stops as "usage unknown") end the run;
  failed runs can be resumed.
- "Continue without it" depends on the role: a drafter can leave if another drafter and another editor remain (one draft
  left skips review and becomes the spine); a failed editor or auditor leaves only that role and all drafts stay.
- Codex usage-limit messages give a reset time ("try again at Nov 24th, 2026 5:05 PM" or same-day "5:05 PM"); only the
  parsed timestamp leaves the worker. It is shown in the pause sheet and remembered: the seat picker warns about a limited
  subscription with its reset time, the approval sheet lists each subscription's state, and a suggested tier replaces a
  limited default with the closest available model and says so.
- Fixed from acceptance: swapping a drafter now also replaces its copy in the editor pool (Sol stayed in Balanced's pool).
  Editor spine labels like "Draft A" are read as "A" (Private table 3 needed a 30 s repair for this).
- Owner Pause: the table stops before its next call; calls in flight finish and are kept; Resume continues.

### C. Errors you can act on
`TableFailureText` gives one plain sentence and one action for all 22 failure codes (Swift and Python), pauses and run-level
stops, with the technical text in a Details disclosure and in the receipt's FAILED CALLS section. A test reads every code
literal from the Swift and Python sources and fails if one has no specific text, or if any text has an em dash or an
exclamation mark. Money shows euros first with dollars in brackets, from the ECB daily reference rate (cached, refreshed
weekly, date shown); amounts under a cent show 4 decimals. Accounting, caps and budget files stay in USD because OpenRouter
bills in USD.

### D. A table you can find and come back to
Owner decision: **own sidebar screen**. "Table" sits right after Roundtable in the sidebar, with the session's question,
its session controls, the table, and "Runs in this session" (newest first; any run can be reopened with its result and
receipt; older runs are read-only). The Classic Roundtable screen is unchanged apart from a one-line link to the new screen.
Pause button during runs; "The limit resets at …" in the pause sheet.

### E. Tests and cleanup
- `openFixture` made robust in both native suites (it clicked before the first launch was ready and didn't scroll the lazy
  session list far enough). test00 and test08 passed in two back-to-back full runs.
- test09, test10, test12 fixed (a clipped "Local AI readiness…" button reported hittable while its centre was outside the
  scroll area). test11 kept; it skips by its own design without a local-only Ollama daemon. Nothing retired.
- New native tests: test16 run history, test17 pause on failure (sentence, action, Details, three choices, completes),
  test18 seat-picker reasons (Same family switch, Check again, Claude CLI line).
- All 11 agent worktrees removed and their `worktree-agent-*` branches deleted after confirming every commit is on
  `roundtable-v2` (one more from this pass is still lock-held by the agent harness; all its commits are applied).

## Test counts

| Suite | Start of pass | End of pass |
|---|---|---|
| Swift (`scripts/build-mac.sh test`) | 633, 1 skipped, 0 failures | **683, 1 skipped, 0 failures** |
| Python (`python3 -B -m unittest discover -s tests`) | 345, 1 known Guardian-fixture error | **352, same 1 known error** |
| Native UI (`scripts/test-native-ui.sh`) | 16 ran: 00-07, 13, 15 pass; 09-12 fail; 08 flaky; 14 passed alone | **19 ran: 18 pass, test11 skipped (by design), 0 failures**, on the final branch (and in two earlier back-to-back runs) |

## Live calls and dollars (pass budget: OpenRouter stop $1.00, Claude 20, Codex 0)

| OpenRouter | Claude calls | Codex | Ollama |
|---|---|---|---|
| **$0.0659** (receipts: $0.0017 + $0.0045 + $0.0597) | **10** | 1 attempt, refused at once by the ChatGPT usage limit (no usage) | 6 calls (free) |

openrouter.ai showed **$0.01** after the Fast table, matching the receipts ($0.0062 then, rounded to cents). The owner
didn't read the figure again after the Balanced table.

## The four acceptance tables (from the app, owner watching)

| Table | Seats | Result |
|---|---|---|
| 1 Claude-only | Same family on: Sonnet (Skeptic lens) + Haiku (Builder lens), Sonnet fixed editor | Complete, 5 Claude calls, 77 s of model time (drafts 20.2 / 14.3 s, reviews 5.1 / 6.0 s, edit 31.9 s). 2 margin notes, 9 claim marks. |
| 2 Fast | Meta Muse Ember (for Sol) + DeepSeek V4.1 Flash, Sonnet editor | Complete, 4 OpenRouter + 1 Claude, about 47 s (edit 29.3 s). Receipt $0.0045. Owner: "ran very fast". |
| 3 Private | qwen3.5:35b + gemma4:26b, 35b editor | Complete, 6 local calls, one model at a time, 3 min 5 s. 35b draft 47.8 s including a ~15 s load. One edit needed its repair ("DRAFT A" label, now accepted directly). |
| 4 Balanced | Opus + Muse Ember (for Sol) + Kimi K3.1 Pro; Gemini 4 Hydrogen auditor | Complete, 10 calls (4 Claude, 6 OpenRouter) with a real challenge round (Opus vs Kimi), Opus edit 57.5 s, Gemini audit. Receipt $0.0597. Found the editor-pool bug (fixed in B). |

## Remaining issues

1. **Session 2 changes have not run live.** Pause-on-failure, role drops, owner Pause, subscription limits, euro display,
   the new screen and history are covered by unit, fixture and native UI tests only. The next live table is the check;
   the pass used $0.07 and 10 Claude calls, so budget remains.
2. **Ad-hoc signing means Keychain prompts after rebuilds.** The OpenRouter item that Connect OpenRouter creates trusts the
   app by its signature; an ad-hoc signature changes with every build, so macOS asks again after `make-dev-app.sh`.
   Creating the "BeanieKit Dev" signing identity (steps in `make-dev-app.sh`'s warning) fixes this for good.
3. Claude's usage-limit message isn't parsed for a reset time (no captured sample); a Claude limit is remembered for an hour.
4. If another app loaded a local model with a different context window, Ollama's MLX runner keeps that window for the first
   table call (reported upstream; our window is fixed per Mac, so tables themselves are consistent).
5. test11 needs a local-only Ollama daemon to run; it skips here.
6. One agent worktree (`.claude/worktrees/agent-aecfae2c61af08688`) is lock-held by the harness; all its commits are on
   the branch. Remove it with `git worktree remove` after this session ends.
7. The benchmark was not rerun in this pass (out of scope); the command in BUILD_REPORT.md now has working OpenRouter and
   local seats.

## Builder choices to review

The numbered list in `docs/roundtable/FIX_PROGRESS.md` → "Builder choices to review" (14 items). The ones most worth a look:
pausing on every seat failure (including tool-boundary replies, which are still rejected); a two-drafter table can continue
with one draft; a remembered subscription limit warns instead of blocking; tier substitutes never pick a China-hosted model
for a seat that wasn't; euros are display-only; one help-text line in the Butler dock's screen switch for the new Table
screen; the Table screen has its own copy of the saved-sessions sheet so the Classic screen stays unchanged; unloading other
apps' Ollama models when they can't share memory.
