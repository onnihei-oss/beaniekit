# Start of the build: what needs you (1 to 2 hours, once)

Updated 2026-11-23 20:50 after your decision to do installs and sign-ins first.

## Already done for you
- The handoff pack is in the repo at `docs/bk2/` (spec, plan, truth map, prompt, critique, reference renders, fonts, Harri sprite).
- `.claude/settings.json` has the extra allow rules the run needs (listed at the end). Your deny rules are unchanged, and three were added.

## Before you start
1. At least 30 GB free disk. Each UI test run leaves a temporary copy of the repo.
2. In a terminal: `caffeinate -dimsu`. Turn screen lock off for the run.
3. New Claude Code session in `~/Code/BeanieKit`. Paste the prompt from `docs/bk2/15_PROMPT_AUTONOMOUS_BUILD.md`.

## Kickoff, with you at the Mac
The session walks you through K1 to K6 and waits for you at each step:
- **K1 signing identity.** Stops the Keychain dialog that would otherwise appear after every rebuild.
- **K2 test scripts once.** Clears macOS permission prompts.
- **K3 design tools.** You see what each tool installs and say yes or no.
- **K4 engine trial.** Codex sign-in, one approval click from you.
- **K5 Max API credit.** Optional.
- **K6.** You type `go unattended`.

## After that
- Stay off the Mac while UI tests run; they take over keyboard and mouse.
- If a session stops on a usage limit, open a new one and type `continue the Workbench build from docs/bk2/BUILD_LEDGER.md`.
- At the end read `docs/bk2/BUILD_REPORT.md` and `docs/bk2/DEFERRED.md`.

## Settings changes made on 2026-11-23 (project file only, nothing global)
Added to allow: creating and switching to `bk2/workbench`; `git revert`; `git show`, `git rev-parse`, `git branch --show-current`; `python3 -B -m unittest`; the 15 offline UI and guard test scripts by name; `xcrun xcresulttool`; `shasum -a 256`; `mkdir -p ~/BeanieKit-backups/…`; `cp -Rpn` (copy that never overwrites); `df -h`.
Added to deny: `scripts/test-approved-*` (they make real provider calls), `screencapture`, `osascript`.
Undo: `git checkout .claude/settings.json` before the first build commit, or `git revert` of commit "bk2 S0".
