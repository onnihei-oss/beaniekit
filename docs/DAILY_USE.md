# Daily use

Install, first launch, where data lives and troubleshooting for the installed app. This was the "Daily use" part of `README.md` until v0.14.0; the README is now the public front page. The short version is in `START_HERE.md`.

Daily use is the installed app, not `swift run`.

## Install

From the main checkout (not a worktree under `.claude/worktrees/`):

```bash
bash scripts/install-app.sh --dry-run   # print the steps without doing them
bash scripts/install-app.sh             # or: just install
```

It builds the release bundle with `scripts/make-dev-app.sh release`, politely quits a running BeanieKit, moves any previous `~/Applications/BeanieKit.app` to the Trash (never `rm`), copies the new bundle there with `ditto`, verifies the signature and prints the installed version. The bundle version comes from the first `## vX.Y.Z` heading in `CHANGELOG.md`.

The app records the checkout it was built from, so the copy in `~/Applications` still finds the engines and your data. Keep the checkout where it is, or reinstall after moving it. Reinstall after updating the checkout too (pull, merge, branch switch): the installed app runs the checkout's engines, and nothing checks that they match the app.

## First launch

1. Open BeanieKit from `~/Applications`.
2. Sign in to the CLIs you want as seats, in Terminal: `claude auth login` and `codex login`. The app only checks that they are signed in.
3. Roundtable > Table: pick seats, enter a question, review the plan and approve the run. Each live run needs your approval.
4. Optional: Settings > Notifications (all off by default); Settings > Engine holds the BeanieKit folder.

## Where your data lives

In the checkout: `local-data/` (sessions, runs, journals, backups), `local-config/` (folder references and settings) and `outputs/` (Markdown saved with "Save to BeanieKit outputs", once you have saved one). They are personal and stay out of Git.

The Table's spend ledger and model registry are the exception: they live outside the checkout, in `~/Library/Application Support/BeanieKit/roundtable-registry.sqlite`. Back up all of it with:

```bash
mkdir -p ~/BeanieKit-backup
ditto local-data ~/BeanieKit-backup/local-data-$(date +%F)
ditto local-config ~/BeanieKit-backup/local-config-$(date +%F)
[ -d outputs ] && ditto outputs ~/BeanieKit-backup/outputs-$(date +%F)
cp ~/Library/"Application Support"/BeanieKit/roundtable-registry.sqlite ~/BeanieKit-backup/roundtable-registry-$(date +%F).sqlite
```

## Troubleshooting

- **"Claude is not signed in" / "Codex is not signed in".** In Terminal run `claude auth login` or `codex login` (a ChatGPT account login; API-key logins are refused). Then in the app press **Resume run**, or **Wait and try again** on the stopped-run sheet.
- **CLI not found.** Claude is searched in this order, one entry per real file: `~/.local/bin/claude`, `/opt/homebrew/bin/claude`, `/usr/local/bin/claude`, then the newest `~/.vscode/extensions/anthropic.claude-code-*darwin-arm64/resources/native-binary/claude`. The path that last signed in is tried first. Codex is looked for at `/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`, `~/.local/bin/codex`, `/opt/homebrew/bin/codex`, `/usr/local/bin/codex`. A Finder launch has a different PATH from Terminal, so a tool found in Terminal can be missing here only if it is outside these places.
- **Engines will not start.** Every engine runs through `/usr/bin/python3`, which on a Mac exists only once the Xcode Command Line Tools are installed (`xcode-select --install`).
- **Logs.** `log show --last 5m --predicate 'subsystem == "io.github.onnihei-oss.beaniekit"'`. Logs are private by default and name the tool, status and exit code, not your text.
- **Build errors about a module cache.** A stale `.build` can hold a bad module cache. Build into another folder: `BEANIEKIT_SCRATCH=.build-alt bash scripts/build-mac.sh build` (the same variable works for `make-dev-app.sh` and `install-app.sh`).
- **Data location and backup.** See "Where your data lives" above.
- **Sign-in expiry.** When a CLI sign-in expires, the live seat stops until you sign in again as above.

