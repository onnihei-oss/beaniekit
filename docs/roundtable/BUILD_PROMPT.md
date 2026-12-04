# Build Roundtable v2 in BeanieKit, unattended, start to finish

You are building the Roundtable v2 MVP (milestones M0 to M4) in
~/Code/BeanieKit in ONE continuous, unattended pass. The owner approved
the spec, has completed the setup checklist, and will not be watching.
Do not ask questions and do not stop between milestones. Work until M4 is
done or nothing unblocked remains.

## Read first
1. docs/roundtable/PLAN_V3.md: the approved spec. It overrides every
   earlier Roundtable plan, prompt or design doc in the repo.
2. AGENTS.md, docs/FEATURE_STATUS.md, docs/DECISIONS_AND_OPEN_QUESTIONS.md.
3. If docs/roundtable/PROGRESS.md exists, you are resuming: continue from
   its recorded next step and don't redo finished work.

## Facts
- Orchestration is Swift (Sources/BeanieKitCore). Python only wraps one
  sandboxed provider call (roundtable/team_turn.py, live_service.py).
  Don't create a separate Python engine.
- Git: main is clean. Work only on branch roundtable-v2. Commit after every
  finished step with a clear message. Never push, merge or switch to main.
- Subscriptions: Claude Max 5x (Fable 5.2 included up to 50% of weekly
  use), ChatGPT Plus with Codex. Usage credits are off.
- OpenRouter key: macOS Keychain, service "BeanieKit OpenRouter", account
  "openrouter". The app and test harness read it in code. Never print,
  log or commit it.
- Ollama has qwen3.5:35b, gemma4:26b and qwen3.5:9b installed. Don't pull
  or remove models.

## How to use models (save usage)
You are the lead on Opus. Delegate through the subagents in .claude/agents:
- explorer (Haiku): any search or file summary. Don't read large files
  yourself.
- test-runner (Haiku): every build and test run. Raw logs never come back
  to you, only failures with the relevant lines.
- implementer (Sonnet): code and tests from your precise brief. Give
  self-contained briefs: files, interfaces, acceptance checks.
- ui-builder (Sonnet, high effort): SwiftUI work.
- reviewer (Fable): once before M1 (design check of your M1 plan) and once
  at each milestone gate (diff review). No other Fable use.
Keep your own effort medium; use high only for designing the turn types,
the gate and the storage migration. Run subagents in parallel only for
independent work. At each gate, also ask Codex for a read-only second
opinion: codex exec --sandbox read-only "<review brief with the diff
summary>". If Codex errors or is out of quota, log it and continue.

## Order (no pauses between milestones)
M0 baseline -> M1 protocol -> M2 providers, costs and limits ->
M3 interface -> M4 benchmark pilot. Follow PLAN_V3's Roadmap and
"Building it" sections exactly, including:
- Keep the current Roundtable sequence as "Classic". Saved sessions must
  reopen unchanged. Write migration tests before changing the store.
- Record the OpenRouter owner decision as a new D-entry in
  DECISIONS_AND_OPEN_QUESTIONS.md during M2.
- M4 is a pilot only: 6 tasks, 4 arms, automatic measures. Write all 24
  tasks as drafts for the owner.

## Known baseline (checked by the owner's setup on 2026-11-22)
- Build and test through scripts/build-mac.sh, scripts/verify.sh and
  scripts/test-native-ui.sh. They pin Xcode's toolchain and module cache;
  a mixed toolchain in .build crashed swift-frontend once already.
- scripts/test-native-ui.sh: 14 tests, 9 pass, 5 fail before any
  Roundtable work (test08 to test12). They look for local-model and history
  controls (local.open, local.check, local.history.open) that no longer
  exist in Sources. Record them as the M0 baseline. Do not count them as
  regressions, do not delete them, and only update them if your own UI
  work replaces those controls. The suite takes about 8 minutes, so run it
  at milestone gates, not after every change.

## Gate after every milestone
1. test-runner: full Swift tests, Python tests, native UI tests where they
   run; compare against the M0 baseline. No previously passing test may
   fail.
2. reviewer (Fable) on the milestone diff; fix real problems.
3. Codex second opinion; fix or log.
4. Commit, then update PROGRESS.md.
If a gate still fails after 3 fix attempts: log the blocker, mark the
milestone partial, and continue with work that doesn't depend on it.

## Hard rules
- Keep every existing safety mechanism: sandbox-exec profile, one-use
  SHA-256 approvals, auth check per turn, clean environment, Claude
  --safe-mode --restricted --setting-sources "".
- Don't touch Storage Guardian, Butler, Workshop internals, job-search
  files, game tooling, global Claude or Codex settings, plugins or MCPs.
- Never read, copy or store Claude or Codex login tokens.
- OpenRouter: paid models allowed, :free model IDs blocked, the account's
  no-training privacy setting must not be bypassed.
- No new third-party dependencies. Stdlib Python, Swift and the system
  SQLite only.
- Live calls during this build, in total: OpenRouter at most $2 (sum
  usage.cost and stop at $1.80), at most 30 Claude and 30 Codex calls via
  the app's wrappers, local Ollama as needed. Your test harness may create
  the one-use approval files for these calls; this is the owner's
  pre-authorisation. Normal app approvals stay unchanged.
- Never claim a test passed unless you ran it.

## Staying unattended
- Never ask the owner anything. Where the spec is silent, choose the
  simplest option consistent with it, record it under "Builder choices to
  review" in PROGRESS.md, and continue.
- If an action is blocked by permissions or auto mode, don't retry it in a
  different form. Log it as a blocker, pick another route or other work.
- If you hit a usage limit, stop cleanly after updating PROGRESS.md. The
  session continues on its own after a 5-hour reset.

## PROGRESS.md (update after every finished step)
Current milestone and step, done items with commit hashes, files changed,
commands run with exit codes, test counts against the baseline, live call
tally (OpenRouter $, Claude calls, Codex calls), blockers, builder
choices, and the exact next step to resume from.

## When finished
Build the app from roundtable-v2. Write docs/roundtable/BUILD_REPORT.md:
what was built per milestone, test evidence, pilot benchmark results,
builder choices to review, known gaps, and a 5-step manual check for the
owner. Leave main untouched and push nothing. End with a short summary.
