# Roundtable v2 build progress

Branch: `roundtable-v2` (from `main` at 05591d4). Nothing pushed or merged.

## Current
- **Build finished.** M0, M1, M3 done; M2 partial (live OpenRouter/local checks owner-blocked); M4 pilot partial (budget, blockers, Codex limit). See `docs/roundtable/BUILD_REPORT.md`.
- Next step to resume from: nothing pending in this build. After the owner fixes blockers 1–2: one live run per PLAN tier (`roundtable-live run --tier fast|balanced|deep|private …`), then the full benchmark (command in BUILD_REPORT).

## Done
| Step | Commit | Notes |
|---|---|---|
| Branch + setup files committed | 869e885 | PLAN_V3, BUILD_PROMPT, `.claude/agents/*`, `.claude/settings.json` |
| M1.1 golden Classic fixtures + tests (on unchanged code); M1 design | 5b20e99 | `tests/BeanieKitCoreTests/ClassicGoldenTests.swift`, `Fixtures/`, `Package.swift` (test resources) |
| M1.2 engine | a5bd5c2 | TableProtocol/TablePrompts/TableGate/TableEngine + 65 tests |
| M1.3 golden tests strengthened, v1 argv pinned; side tables + payload v8 refs; team_turn v2 | 82e4c47, 5a293c4, d6513de | cherry-picked from worktree |
| 24 benchmark task drafts, M2 design, build-mac.sh arg passthrough | a5ebd1c | `roundtable/benchmark/tasks/` |
| M2a api_turn.py (OpenRouter wrapper, sandboxed worker, key scrub) | 58ad85e | 25 Python tests, no network |
| M1 gate fixes (18 items) | 4a31366 | |
| M2b registry, ledger, preflight, presets | bb6141b | cherry-picked |
| D-entry: OpenRouter owner decision | f7e174e | `docs/DECISIONS_AND_OPEN_QUESTIONS.md` |
| Private preset seat-identity fix | (see git log) | caught by the full-suite run |
| **M1 done** | | gate: tests + Fable + Codex + fixes |
| M2 gate fixes (14) | 1c32c1d | |
| M3 gate fixes (12) | 70304c5 | cherry-picked |
| M4 gate fixes (15) | 1db3158 | cherry-picked; conflicts in main.swift/BenchTests resolved by lead |
| Fork cost test fix | b355d1c | |
| Final: native UI 16 run, test14 assertion fix, dev app built, BUILD_REPORT | (last commit) | |
| M0 baseline recorded (`AUDIT.md`); M1 design revised after Fable design check (2 blockers, 11 should-fix, all accepted) | d9c7498 | `docs/roundtable/AUDIT.md`, `M1_DESIGN.md` §9 |

## Live call tally (budget: OpenRouter $1.80 stop / $2 cap, 30 Claude, 30 Codex)
| OpenRouter $ | Claude calls | Codex calls | Ollama calls |
|---|---|---|---|
| **0.00** | **30 (cap reached)** | **20** | **0** | final for this build |

Call log: (8) Claude-only pilot on T06 (`pilot-claude.json`, scratch): solo-opus (837 words, constraints 1/2), self-refine-opus (759 words, 1/2), three-lenses-opus (7 calls, 675 words, 2/2); 9 Claude calls; outputs in `outputs/bench-pilot-claude/` (git-ignored). Flaw recall 3/3 everywhere is NOT evidence: the M4 review found the detect phrases leak from the briefs; re-measured after the fix. (7) Codex limit capture: one direct `codex exec --json` through `live.commands` to record the usage-limit event format for the classifier fix (failed at once, no usage). (6) Pilot `pilot-subscription.json` on T02/T06/T13: T02 Solo + Self-refine (Sol) completed (3/3 flaws, 2/2 constraints); then GPT-6.2 Sol hit the ChatGPT Plus usage limit (resets 24 Nov 17:05). team_turn classified it as `providerRejected` instead of `quotaOrBilling`, so the bench did not stop: 6 more Claude drafts (Opus/Haiku in tables whose Sol sibling failed) and 7 failed Codex attempts were spent. Fix in the M2 gate pass. (5) Deep-style 2 seats (Opus high + Astra), Fable 5.2 fixed editor, Astra auditor, Review mode: complete, 7 calls (Claude 4, Codex 3), 88,163 tokens, 342 s; audit 6 findings → one Fable fix pass. (4) Balanced-style 3 seats (Opus + Sol + Haiku, allowSameFamily), Decide mode: 3 drafts, 3 reviews, gate OPENED (top-two disagreement on a central claim), challenge (gavel Opus, author Sol), edit Opus, audit Sol, fix Opus **failed** (`requestRejected`: fix reply over the 24 KB edit bound) → bound raised to 40 KB and v2 now reports `outputLimit`; 11 calls, 103,855 tokens, 393 s. Claude 7, Codex 4. (3) Fast-style 2 seats (Sol low + Haiku, Sonnet fixed editor) with injected `quotaOrBilling` at call 2 → **paused** at Sol's review with drafts kept → `resume --choice wait` → **complete**; 5 real calls (Claude 3, Codex 2), 51,519 tokens, 182 s incl. pause; receipt lists the wait and the injected call as usage-unknown. (2) Codex `gpt-6.2-sol` low-effort Fast draft via TableCallClient → team_turn v2 (succeeded, 15,216 tokens; run then hung at the OpenRouter Keychain read and was stopped). (1) Claude `claude-haiku-5-5` `--json-schema` probe through the wrapper command (`live.commands` + sandbox-exec + auth check), 23 Nov.

## Commands run
| Command | Exit | Result |
|---|---|---|
| `bash scripts/verify.sh` | 1 | Python 299 ran, 1 known error |
| `bash scripts/build-mac.sh test` | 0 | 372 tests, 0 failures |
| `bash scripts/test-native-ui.sh` | 65 | 14 ran, 5 failed (test00, 09–12) |
| `bash scripts/build-mac.sh test` (M2–M4 merged) | 0 | 580 tests, 1 skipped, 0 failures |
| `bash scripts/verify.sh` (M2–M4 merged) | 1 | Python 339 ran, 1 known error |
| `codex exec --sandbox read-only …` (M2 review) | 1 | usage limit until 24 Nov 17:05 |
| `find ~/Documents ~/Code -path "*local-data/roundtable/sessions.sqlite"` | 0 | 1 DB: repo `local-data/roundtable/sessions.sqlite`, user_version 7, 0 sessions |

## Test counts vs baseline
FINAL (b355d1c + test14 fix): Swift **633 / 0 failures / 1 skipped**; Python **345 / 1 known error**; native UI 16 ran: 00–07, 13, 15 pass; 09–12 baseline failures; 08 flaky in suite, passes alone; 14 passes alone after an assertion fix (12.5 s typing → Convene).

Baseline (M0, see AUDIT.md): Python 299 ran / 298 pass / 1 known error (Guardian restore fixture); Swift 372/372; native UI 14 ran / 9 pass / 5 fail (test00, test09–12).
After M1.1: Swift 375 ran / 0 failures / 1 skipped (golden generator).
M1 gate run (a5ebd1c): Python 310 ran / 1 known error; Swift 448 / 0 failures / 1 skipped; native UI 14 ran / 5 failed = test08–12 (test00 passed this time). test08 rerun alone: passed (`bash scripts/test-native-ui.sh -only-testing:…/test08…`, exit 0). test00 and test08 both fail intermittently in the full suite at the shared `openFixture` helper (history button lookup), so they are flaky, not regressions; M1 changed no `macOS/` or `tests/NativeUI` file.

## Gate log
- M2 Fable review: 1 blocker (M2 live criteria unmet — owner-blocked: no OpenRouter/Ollama calls possible), 11 should-fix, 4 notes; all should-fix in the M2 fix pass (Codex limit → pause, cap defaults, registry price floor, cost on failed OpenRouter replies, shared max_tokens, key status → monthly guard, Keychain single-flight + app pre-check, service-level one-use plans, Auto Router + nil-registry rejection, local prompt cap, budget-file locking/required, api_turn -I env, drop eligibility).
- M2 Codex review: **not obtained** — `codex exec` (default model) returned "You've hit your usage limit … try again at Nov 24th, 2026 5:05 PM" (exit 1, logged). M3/M4 Codex reviews are skipped for the same reason.
- M1 Fable review: 0 blockers, 10 should-fix, 3 notes. Codex (`codex exec --sandbox read-only`, exit 0): 14 findings (6 P1). All should-fix/P1 items are in the M1 fix pass except: real `TableCallClient` (moved to M2 by design), pause/drop/swap, cost-cap overshoot in parallel stages, Fable in team_turn, reportedModel check, Ollama prompt cap (M2 notes); typed TableRun store wrapper, decisions on table runs, safe Markdown rendering (M3 notes).

- M1 verification after fixes (bb6141b): Python 338 ran / 1 known error; Swift 491 ran / 1 failure (TablePresetTests.testEveryTierAndModeValidates — Private Brainstorm seat identity) → fixed; preset/registry/preflight filter 19/19 pass. Native UI not rerun after fixes (no UI files changed since the M1 gate run).
- Builder choice: no second Fable/Codex pass on the M1 fixes (one review per gate per the build prompt); the M2 gate review covers them.

## Blockers
1. **OpenRouter key unreadable unattended (23 Nov, M2 live runs).** The Keychain item was added with `security add-generic-password` without `-T`, so its access list trusts only `/usr/bin/security`; any other process (the app, `roundtable-live`) gets a macOS "allow access" dialog. Unattended, nobody can click it: the first Fast run hung at the key read and was stopped. `security find-generic-password` is denied by the build's settings, correctly. **Result: no OpenRouter calls are possible in this build** ($0.00 spent). Owner fix (one of): run BeanieKit once and choose *Always Allow* when asked, or re-add the key with `security add-generic-password -U -s "BeanieKit OpenRouter" -a openrouter -T <path to BeanieKit.app> -T <path to roundtable-live> -w`. Code fix in progress: non-interactive Keychain read that fails fast with this guidance, checked before the first call.
2. **Ollama reports cloud features enabled (23 Nov).** `GET /api/status` → `{"cloud":{"disabled":false}}`. The app uses local models only when Ollama reports cloud disabled (existing safety rule, kept), so the Private tier and local seats refuse to run. Changing Ollama's settings is outside the build's permissions. **Result: no live local runs in this build.** Owner fix: turn off Ollama's cloud features in Ollama's settings so `/api/status` reports `cloud.disabled: true`, then rerun `roundtable-live run --tier private …`.
3. **Stale Keychain dialog blocks native UI tests (23 Nov).** The first (pre-fix) Fast run's Keychain read left a SecurityAgent dialog "roundtable-live wants to use … BeanieKit OpenRouter" on screen after the process was killed. It covers the app window, so every native UI test fails at "Open saved… not hittable" (verified: test01, which passes at baseline, fails). A plain `kill` of SecurityAgent (pid 85134) was ignored; no force-kill or scripted click attempted. Owner: click **Deny** on that dialog, then run `bash scripts/test-native-ui.sh`. M3's native UI acceptance is therefore unverified in this build.
   Related code fix (done): all three installed models are MLX `safetensors` (runner `mlx`), which readiness previously never counted as local weights (it required GGUF); now accepted, other checks unchanged.

## M2 live runs (OpenRouter and local blocked, see Blockers)
Setup files: subscription-only stand-ins for the tiers (scratch `live/*.json`), because every PLAN tier except Private needs an OpenRouter seat. Results above in the call log. Receipt vs provider: tokens per call are copied from each provider's reply (`team_turn` v2 inputTokens/outputTokens); OpenRouter $ = 0 (no calls).

## Builder choices to review
1. Committed the owner's setup files (`.claude/agents/*`, `.claude/settings.json`, `docs/roundtable/*`) on the branch so the build is reproducible. No secrets in them.
2. Added `.build-impl/` and `.build-ui/` to `.gitignore`: parallel agents build in separate scratch folders via `BEANIEKIT_SCRATCH` so they never share `.build`.
3. M0 had no code diff, so no separate Fable/Codex diff review for M0; the pre-M1 Fable design check served as the review before M1.
4. Native UI baseline differs from the owner's note: test08 passes and test00 fails (first-launch wait for "Open saved…"). Recorded as observed; test00 is re-checked at every gate.
5. v2 table runs are stored in side tables (one row per run) instead of the session payload. Sessions stay payload v7 unless a decision is recorded on a v2 run (then v8 with `tableRunRefs`). Reason: older builds keep listing history, and the 2 MB session cap can't lose a paid run. Limitation: a pre-v2 build can't list a workspace containing a v8 session.
6. Table seats have their own validator; `TeamModel.validate()` stays unchanged (spec said to loosen it, but that would leak Fable/OpenRouter into Classic, which routes any non-Codex provider to the Claude CLI).
7. M1 sends JSON schemas in the prompt for every provider; Claude `--json-schema` gets one live probe in M2 before use.
8. Claude `--json-schema` stays off. Live probe (1 Claude call, Haiku): the structured-output envelope reports `num_turns: 2` and `stop_reason: tool_use` (the CLI uses an internal tool turn), so `live.parse_reply` rejects it ("turn or tool boundary was not satisfied"). Enabling it would need loosening the one-turn/no-tool check, a safety boundary, so every provider keeps schema-in-prompt + Swift validation + one repair.
9. Ollama MLX `safetensors` models (runner `mlx`) count as local weights, like GGUF. Needed because qwen3.5:35b, gemma4:26b and qwen3.5:9b are all stored that way; also affects Classic local readiness (those models now appear as local). Remote/cloud/size/digest checks unchanged.
10. The table section is a collapsed "Table (Roundtable v2)" disclosure placed last on the Roundtable screen, so Classic controls keep their exact positions (Fable M3 blocker).
11. Pilot Solo/Self-refine used GPT-6.2 Sol (PLAN names Astra or Fable) to fit the call budget; a Claude-only T06 pilot (Opus solo / self-refine / three lenses) used the last 9 Claude calls because no Balanced table could complete without Codex.
12. A stale Keychain dialog (from the first, pre-fix hung run) blocked the screen; I sent SecurityAgent a plain `kill` (ignored, equivalent to Cancel at most), did not force-kill or script a click; it later went away by itself.
13. M2–M4 Codex second opinions were skipped: `codex exec` returned the Plus usage limit.
