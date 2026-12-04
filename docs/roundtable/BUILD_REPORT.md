# Roundtable v2 — build report (M0–M4)

Branch `roundtable-v2` (from `main` at 05591d4). Built unattended 22–23 Nov 2026. Nothing merged into `main`, nothing pushed.
This is still a prototype: the evidence below is unit/fixture tests, a native UI suite run on this Mac, and a handful of real
subscription runs. It is not a shipped or signed app.

## In one paragraph

The new protocol (structured drafts → anonymous cross-review with Borda ranking → headroom gate → challenge → edit by another
family → audit → one fix pass) is built in Swift next to the unchanged "Classic" pipeline, with storage that keeps old sessions
reopening byte-identically. OpenRouter, Fable, a model registry, preflight costs, per-run caps, a usage ledger and
pause-and-ask on limits are built and fixture-tested. The table interface (chairs, placards, badges, gavel, seat picker,
approval, run strip, pause sheet, result with margin notes and a till-slip receipt) is in the Roundtable screen as a
collapsed "Table (Roundtable v2)" section. A benchmark runner with automatic measures and a blind pairwise pack is built.
**Two owner-side blockers stopped part of the live verification**: the OpenRouter key in Keychain cannot be read by any
process except `/usr/bin/security` without a macOS approval dialog, and Ollama reports its cloud features enabled (the app
then refuses local models by design). So every live run used Claude and Codex subscriptions only, and the pilot is small.

## What was built, per milestone

| Milestone | Status | What exists |
|---|---|---|
| M0 baseline | done | `docs/roundtable/AUDIT.md`: Swift 372/372, Python 299 (1 known Guardian-fixture error), native UI 14 ran / 5 failed (test00, 09–12); one saved-sessions DB found (this repo, 0 sessions). |
| M1 protocol | done | `TableProtocol/TablePrompts/TableGate/TableEngine.swift`: types, JSON schemas in prompts + Swift validation + one repair, per-reviewer shuffled labels, Borda with recorded tie-break, gate rules (a) top-two central disagreement, (b) unanswered high objection on the spine, (c) sourced minority claim, gavel/editor/auditor family rules, spine + graft / fuse, audit + one fix, code checks, claim marks, resumable stage machine with checkpoints, single-use plans, caps checked before every call. Storage: side tables `roundtable_table_runs` / `roundtable_table_setups`; session payload v8 only when a decision references a table run; `user_version` stays 7. `team_turn.py` request v2 (effort, wider bounds, Fable) with v1 byte-identical (pinned argv test). Golden Classic session reopen + rerun tests written before any change. |
| M2 providers, costs, limits | **partial (owner-blocked live checks)** | `roundtable/api_turn.py` (OpenRouter: sandboxed worker, key only in that child's env, per-turn `/api/v1/key` check, `provider.data_collection: "deny"` + ZDR, `:free`/`~`/`openrouter/` blocked, error mapping incl. 402/429/Retry-After, cost on every reply incl. failures). `TableCallClient` (Claude/Codex via team_turn v2, OpenRouter, local Ollama with free-memory `num_ctx`), bounded non-interactive Keychain read, `ModelRegistry` (app-level SQLite, seeded roster, weekly refresh from public endpoints, price floor, jump flags), usage ledger, `TablePreflight` (dollars + Claude/Codex messages + China seats + monthly guard), `TablePresets` (Fast/Balanced/Deep/Private, Auto), pause-and-ask (wait / drop seat / swap, `partiallySubstituted`, 60 s rate-limit wait), Codex usage-limit detection (from a real captured event), `TableRoundtableService` persistence, `roundtable-live` CLI with a locked budget file. D-entry recorded in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`. **Not verified live**: any OpenRouter call, any local Ollama table call (blockers 1–2). |
| M3 interface | done (native UI: Classic tests unchanged, new test14/15 pass; Convene in 12.5 s vs the ~10 s target) | `macOS/BeanieKit/Table*.swift`, `TableController` (Core): six chairs with VoiceOver labels, placards, lock/cloud/coin/flag badges, draggable gavel (+ keyboard alternative), project chip with Private lock, Mode/Table/Tier/High-stakes/Suggest/Convene row, preflight line + popover, seat popover (Recommended / Subscription / OpenRouter / Local, unavailable greyed with reason), approval sheet, stage strip with skip reasons, chair glow/cross (Reduce Motion aware), pause sheet, result with margin notes, claim marks and pixel till-slip receipt, Copy / Save to project / Export Markdown / Follow up / Confirm decision. Fixture mode (`BEANIEKIT_FIXTURE_TABLE=1`) with a visible banner; never calls providers. Starting tables + lenses (`TableLensCatalog`). |
| M4 benchmark | pilot partial | `Bench{Task,Arm,Measures,Runner,Preflight}.swift`, `roundtable-live bench`: arms as configs (solo, self-refine 3-step, best-of-3, three lenses, duo, table, fuse via fork of the same drafts, deep), automatic measures (planted-flaw recall with non-leaking detectors, constraint checks, citation resolve/quote shares with an SSRF-guarded fetcher, words, calls, tokens, dollars, seconds, run-to-run variation), resumable with fingerprints, budget stop, `--remeasure`, blind pairwise pack with a sealed key. 24 task drafts in `roundtable/benchmark/tasks/` (marked drafts for you). |

## Test evidence (commands run on this Mac, final branch state)

| Command | Result |
|---|---|
| `bash scripts/build-mac.sh test` | **633 tests, 1 skipped (golden generator), 0 failures** (baseline 372) |
| `python3 -B -m unittest discover -s tests` (also via `bash scripts/verify.sh`) | **345 ran, 1 error = the known baseline Guardian restore-fixture error**; no new failures (baseline 299). `verify.sh` stops at that error before its Swift-parse step, as at baseline. |
| `bash scripts/test-native-ui.sh` | 16 ran: **test00–07, test13, test15 pass**; test09–12 fail as at baseline (old local controls); test08 failed in the suite and **passed alone** (`-only-testing:…test08…`, the known flaky `openFixture` step, as at the M1 gate); test14 failed on a too-strict run-state assertion (the fixture run finished before the read) → assertion fixed → **test14 passed alone**, typing → approval sheet **12.5 s** (13.3 s in the full run) under UI automation. No Classic test regressed. |
| `bash scripts/build-mac.sh build`, `bash scripts/make-dev-app.sh` | exit 0 → development app at `.build/BeanieKit.app` (unsigned, not notarized) and CLI at `.build/debug/roundtable-live` |

Milestone gates: each had a test run, a Fable review (pre-M1 design check + M1, M2, M3, M4 diff reviews) whose findings were
fixed (M1 18 items, M2 14, M3 12, M4 15) and logged in `PROGRESS.md`. Codex gave a second opinion at M1 (14 findings, folded
into the M1 fixes); at M2–M4 Codex returned "usage limit … try again at Nov 24th, 2026 5:05 PM", so those were skipped and logged.

## Live runs (all through the app's own wrappers)

Budget used: **Claude 30 / 30, Codex 20 / 30, OpenRouter $0.00 / $2, Ollama 0.** (Codex then hit the Plus usage limit.)

| Run | Setup (subscription-only stand-in) | Outcome |
|---|---|---|
| `--json-schema` probe | Haiku, wrapper command | Structured output needs 2 turns + a tool turn, which the one-turn safety check rejects → kept schema-in-prompt for all providers. |
| Fast-style + forced quota | Sol (low) + Haiku, Sonnet fixed editor, `quotaOrBilling` injected at call 2 | Paused with drafts kept → resume "wait" → complete. 5 real calls, 51,519 tokens. Receipt shows the wait. |
| Balanced-style | Opus + Sol + Haiku (same-family allowed), Decide mode | Drafts, reviews, **gate opened** (top-two disagreement), challenge, Opus edit, Sol audit; the fix pass hit the 24 KB edit bound → bound raised to 40 KB, v2 now reports `outputLimit`. |
| Deep-style | Opus (high) + Astra, **Fable 5.2** editor, Astra auditor, Review mode | Complete: 7 calls, 88,163 tokens, 342 s; audit 6 findings → one Fable fix pass. |

Receipt vs providers: per-call tokens come from each provider's reply (Claude result usage; Codex turn usage events).
OpenRouter dollars could not be compared (no calls).

## Pilot benchmark (automatic measures only)

Planned: 6 tasks × 4 arms (Solo, Self-refine, Balanced spine + graft, Balanced fuse). Achieved: **far less**, for three reasons —
OpenRouter and local seats were impossible (blockers 1–2), the build's 30/30 call budget, and ChatGPT Plus's usage limit.
Results were re-measured after the M4 review found that the first detectors leaked words from the briefs (the earlier "3/3
everywhere" was not evidence).

| Task | Arm | Flaws found | Constraints | Words | Calls | Tokens | Seconds |
|---|---|---|---|---|---|---|---|
| T02 review (the original task; the public copy has a stand-in) | Solo, GPT-6.2 Sol | 1/3 | 2/2 | 575 | 1 | 15,555 | 73 |
| T02 | Self-refine, Sol | 1/3 | 2/2 | 572 | 1 (+1 reused) | 16,289 | 70 |
| T02 | Balanced-sub | failed (Sol hit the Plus limit) | | | | | |
| T06 review (session storage design) | Solo, Opus 5.5 | 3/3 | 0/1 (over 700 words) | 837 | 1 | 3,883 | 29 |
| T06 | Self-refine, Opus | 3/3 | 0/1 (over 700 words) | 759 | 1 (+1 reused) | 6,971 | 34 |
| T06 | One model, three lenses (Opus ×3, fixed editor) | 3/3 | 1/1 | 675 | 7 | 40,695 | 72 |

Read this as "the runner and measures work end to end", not as a verdict on Roundtable: no Balanced table completed in the
pilot, and the self-refine arm then was the older 2-call version (now 3 calls). Outputs: `outputs/bench-pilot/` and
`outputs/bench-pilot-claude/` (git-ignored), each with `RESULTS.md`, `blind-pairs.md` and a sealed `blind-key.json`.

**Full benchmark, one command (after the blockers are fixed):**
`.build/debug/roundtable-live bench --workspace . --tasks roundtable/benchmark/tasks --arms roundtable/benchmark/arms/full.json --out outputs/bench-full --budget-file <budget.json>`
It prints a worst-case preflight first; `roundtable/benchmark/README.md` has the budget-file format and prerequisites.

## Blockers for you

1. **OpenRouter key access.** The Keychain item trusts only `/usr/bin/security`. Either run BeanieKit, start a table with an
   OpenRouter seat and choose **Always Allow**, or re-add the key with
   `security add-generic-password -U -s "BeanieKit OpenRouter" -a openrouter -T <path to BeanieKit.app> -T <path to roundtable-live> -w`.
   The app and CLI now fail fast with this guidance instead of hanging.
2. **Ollama cloud features are on** (`/api/status` → `cloud.disabled: false`). Turn them off in Ollama's settings; until then
   the Private tier refuses to run, by design.
3. (Resolved during the build) A stale Keychain dialog from the first hung run covered the screen for a while and blocked UI tests.
   If you see a "roundtable-live wants to use … BeanieKit OpenRouter" dialog, choose **Deny**.

## Builder choices to review

See `docs/roundtable/PROGRESS.md` → "Builder choices to review" (numbered list). The ones most worth a look:
table runs live in side tables, not the session payload; table seats have their own validator (Classic `TeamModel.validate()`
unchanged); Claude `--json-schema` stays off; Ollama MLX `safetensors` models now count as local weights (also in Classic);
the table section is collapsed by default and placed last so Classic controls keep their positions; subscription-only setups
stood in for the OpenRouter tiers in live checks; Solo/Self-refine in the pilot used GPT-6.2 Sol (PLAN names Astra or Fable).

## Known gaps

- No live OpenRouter or local table call has run; `api_turn.py`, the registry refresh against real responses, monthly guard
  with real key limits, ZDR routing and the local memory/context rule are tested against fixtures only.
- Evidence check (fetching cited URLs inside a run) is not in the run pipeline (skipped stage "arrives in M2/M4"); the
  benchmark computes citation validity separately. Research mode's Scout is post-M4 as planned.
- UI: no manual Pause button; lenses are built in, not versioned files, and there is no "Test lens"; the project chip is a
  per-session toggle, not tied to the workspace project; only the latest run is viewable; no "limit resets at" reasons;
  the in-app "also ask one model alone" blind A/B toggle was not built.
- The learning loop, bench understudies, Auto climbing, Extra Deep and Fork-from-here UI are post-M4, as planned.

## 5-step manual check

1. Fix blockers 1 and 2 above. Then `bash scripts/make-dev-app.sh` and open the BeanieKit app it builds; open the Roundtable
   screen and check that the Classic controls look and behave as before.
2. Expand **Table (Roundtable v2)**, type a brief, press **Suggest table** (⌘⇧↩), click a chair and look at the seat popover
   (badges, prices, China flag on Kimi/Qwen), then **Convene** (⌘↩) and read the approval sheet's preflight line.
3. Approve a **Fast** run (cheapest, ~$0.002), watch the stage strip, and read the result: margin notes, claim marks and the
   receipt. Check the OpenRouter dollars against openrouter.ai's activity page.
4. Turn on the Private chip and run a **Private** table (nothing leaves the Mac); then try **Confirm decision** on a finished
   run and reopen the session from history.
5. Run the full benchmark command above with a budget file, then judge `outputs/bench-full/blind-pairs.md` blind before
   opening `blind-key.json`; your judgments decide the defaults (PLAN_V3 kill criteria).
