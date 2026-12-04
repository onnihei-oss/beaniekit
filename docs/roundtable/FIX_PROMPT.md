# Roundtable v2 fix pass: start prompt

Paste everything below the line into Claude Code, started with:
`cd ~/Code/BeanieKit && caffeinate -dimsu claude --permission-mode auto --model opus`
(then `/model` and set effort to high).

Owner adds these to `.claude/settings.json` "allow" before starting:
`"Bash(codesign *)"`, `"Bash(security find-identity -v -p codesigning)"`,
`"Bash(.build/debug/roundtable-live *)"`, `"Bash(git worktree *)"`, `"Bash(git branch -D worktree-agent-*)"`,
`"Bash(sysctl hw.memsize)"`, `"Bash(vm_stat)"`, `"Bash(memory_pressure)"`

---

You are running the Roundtable v2 fix pass on branch `roundtable-v2` in this repo. Read first:
`docs/roundtable/BUILD_REPORT.md`, `docs/roundtable/PROGRESS.md`, `docs/roundtable/PLAN_V3.md` (spec, still binding),
and the owner's plan for this pass: "Roundtable v2: fix and improve pass" (summarised below; it wins over PLAN_V3 where
they differ). Log progress in `docs/roundtable/FIX_PROGRESS.md` after every step, with a "Next step to resume from" line.

## How this session runs
Session 1 is ATTENDED: the owner is at the Mac for workstream A. Ask the owner directly when you need a dialog
answered, a login, or a run watched. Keep questions short and batched. When A is accepted, say "Session 1 done",
commit, and continue into session 2 UNATTENDED: from then on never ask; log choices under "Builder choices to review".
If the owner types "continue" after a usage-limit stop, resume from FIX_PROGRESS.md.

## Step 0: your own research before any code (about 30 minutes, cheap models first)
The owner's plan is a starting point, not gospel. Before changing code:
1. explorer (Haiku), in parallel: map every code path named below (LiveExecutables.discover, live_service.py
   commands/check_auth, TableEngine pause rules, TableController.refreshEnvironment, LocalAIAdapter.readiness,
   TableCallClient local path and num_ctx, make-dev-app.sh). Return file:line references, not file dumps.
2. You (lead) do the web research yourself, since each finding shapes the next search: Claude Code CLI auth on macOS
   (Keychain item, non-interactive children, `claude setup-token`, what `auth status --json` reports per mode);
   Ollama memory behaviour (keep_alive, OLLAMA_MAX_LOADED_MODELS, unloading, MLX runner and num_ctx, how to read
   a model's memory need before loading); macOS code signing with a self-signed identity and Keychain ACLs;
   SwiftUI patterns for long-running cancellable work if D needs them. Prefer official docs and source.
3. Write docs/roundtable/FIX_RESEARCH.md: what you confirmed, what contradicts the plan, and what you will do
   differently. Where you disagree with the plan, follow your evidence and say why. Then start workstream A.

## Agents and models
Spend usage where it changes the result, nowhere else:
- Haiku (explorer, test-runner): searching, reading logs and test output, running suites, summarising diffs.
- Sonnet (implementer, ui-builder): well-specified code changes and UI work from a brief you wrote.
- Opus (you): diagnosis, design decisions, anything touching the engine state machine, concurrency, Keychain,
  sandbox or auth, writing briefs, and judging agent output. Do small, risky edits yourself rather than briefing.
- Fable: one review at the end only.
- Escalate, don't grind: if a Haiku agent's answer looks thin, rerun that one question yourself; if a Sonnet
  agent fails the same task twice, take it over. Give every agent a tight brief with file:line pointers and the
  acceptance check, so it doesn't re-explore the repo.
- Keep your own context lean: delegate test runs and broad reads, ask for summaries, not dumps.
Use the agents in `.claude/agents/`: explorer and test-runner (Haiku) for search and test runs, implementer and
ui-builder (Sonnet) for code, reviewer (Fable) ONCE at the end of session 2 on the whole pass diff (fallback: opus).
No Codex second opinion (Codex is out until 24 Nov 17:05). Parallel agents build in separate scratch folders via
BEANIEKIT_SCRATCH, as before. Build and test only through scripts/build-mac.sh, scripts/verify.sh,
scripts/test-native-ui.sh, scripts/make-dev-app.sh.

## Workstream A: live paths from inside the app (session 1, attended)
Facts found by the owner's review (verify before relying on them):
- In-app Claude seats fail `claude auth status --json` (exit 1, reply present) inside sandbox-exec; the same check
  passed from the Terminal-launched build. Suspects: LiveExecutables.discover() picks ~/.local/bin/claude before
  /opt/homebrew/bin/claude (an old, logged-out copy may exist), and/or the Keychain item "Claude Code-credentials"
  refuses a non-interactive app-launched child (errSecInteractionNotAllowed).
- Local readiness is fetched once per app launch with a 3 s timeout and never retried; any failure labels every
  model "Not installed". The owner's three models pass parseModels' checks (safetensors/mlx, 64-hex digest).
- Dev app is unsigned, so Keychain "Always Allow" does not survive a rebuild.
Do:
1. Ask the owner for the output of the diagnostic block in the plan (binaries, auth status per binary, Ollama
   status, crash reports). Diagnose from it.
2. Claude discovery: test each candidate with the same sandboxed auth check, keep the first that passes, persist the
   chosen path, show it in the seat picker. If none passes, show found paths and the exact login command.
   Only if the trusted binary still fails from the app: add an opt-in token route (`claude setup-token` value kept in
   BeanieKit's own Keychain item, passed only to the Claude child as CLAUDE_CODE_OAUTH_TOKEN). Keep check_auth's
   requirement of a first-party claude.ai subscription; if token mode reports differently, stop and ask the owner.
3. make-dev-app.sh: sign with the owner's "BeanieKit Dev" code-signing identity when present (`security
   find-identity -v -p codesigning`), ad-hoc otherwise, with a printed warning. Same for roundtable-live.
4. In-app "Connect OpenRouter": SecureField that writes the Keychain item from the app (app owns the item), replaces
   an existing one only after confirmation, never displays or logs the key.
5. Local readiness: retry with backoff, "Check again" in the seat picker, distinct reasons: Ollama not reachable;
   cloud features on (name ~/.ollama/server.json "disable_ollama_cloud": true or OLLAMA_NO_CLOUD=1, restart
   Ollama); not installed (ollama pull <name>).
6. If crash reports exist for BeanieKit, fix the cause.
7. Local memory fit (owner report: some local models can be selected but don't fit in memory). Read the Mac's
   unified memory (sysctl hw.memsize) and current pressure; estimate each model's need (file size plus context
   cache at the num_ctx the app sends). In the seat picker, mark models that won't fit ("needs ~X GB, this Mac has
   Y GB free") before they can be seated. Run local seats one model at a time and unload between seats (keep_alive
   0 or equivalent) so two large models are never resident together, unless both fit with margin. Make the Private
   preset choose seats that fit this Mac (for example qwen3.5:35b alone with a second lens, or 35b + 9b), and say
   in the approval sheet which models load and how much memory they need. Measure on the owner's Mac, don't guess.
Acceptance (owner watching, from the app, not the CLI): one Claude-only table, one Fast, one Private (time each
local turn; check MLX respects num_ctx; adjust Private limits from measurements), one Balanced with Codex seats
swapped for available ones. Compare receipt OpenRouter dollars with openrouter.ai activity (owner reads it).
Live budget for the whole pass: OpenRouter stop at $1.00 (cap $1.50), Claude 20 calls, Codex 0. Track in
FIX_PROGRESS.md.

## Workstream B: failures cost nothing (session 2)
- Any seat failure (auth, quota, unavailable, invalid reply after repair, timeout) pauses with finished work kept:
  wait / continue without it / swap. Never fail a run while a valid choice remains. Keep all existing safety rules.
- Preflight shows per-subscription state (signed in, out of quota until <time> from captured reset messages);
  unavailable seats greyed before Convene. Tiers propose a same-tier substitute for an unavailable default and show
  the swap in the approval sheet.
- Tests: fixture with injected auth failure at call 1 pauses, keeps the other draft, completes after "continue
  without it"; same for timeout and invalid reply.

## Workstream C: errors you can act on
One plain sentence plus one action per failure, technical text in a Details disclosure and in the receipt.
Follow the human-writing skill's rules (no jargon chains, no em dashes). Cover every TableCallError code and the
team_turn failure codes.

## Workstream D: a table you can find and come back to
- Placement: OWNER DECISION, recorded at the top of FIX_PROGRESS.md before session 2. Implement what it says. Keep
  every Classic control and Classic test working.
- Run history per session with each run's receipt; reopen any past run.
- Pause button during runs; "limit resets at" in pause sheets.

## Workstream E: tests and cleanup
- Fix the flaky openFixture helper (test00, test08). Rewrite test09 to test12 for current controls, or retire with a
  note in FIX_REPORT.md. Add native UI tests for pause-on-failure and seat-picker reasons.
- After confirming every worktree commit is on roundtable-v2: `git worktree remove` the 9 agent worktrees and delete
  their worktree-agent-* branches.

## Rules (unchanged from the build)
Never touch Guardian, Butler, Workshop, job-search or game tooling, or global settings. Never read tokens or keys
(Claude credentials, Codex auth, the OpenRouter key). No new dependencies. Never push, merge or switch to main.
:free OpenRouter models stay blocked. Commit after each workstream with tests green against the new baseline.

## End
Write docs/roundtable/FIX_REPORT.md: what changed per workstream, test counts vs the start of the pass, live calls
and dollars, the four acceptance tables with receipts, remaining issues, and builder choices. Then stop.
