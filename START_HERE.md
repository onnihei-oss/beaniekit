# Start here: daily use

BeanieKit is a prototype built from source for this Mac (see `README.md` > Limits and `docs/FEATURE_STATUS.md`). Daily use is the installed app.

## Install or update

From the main checkout (the script refuses worktrees):

```bash
bash scripts/install-app.sh --dry-run   # preview the steps
bash scripts/install-app.sh             # or: just install
```

It builds the release app, quits a running BeanieKit, moves the old copy to the Trash, installs `~/Applications/BeanieKit.app`, verifies the signature and prints the version.

## First launch

1. Open BeanieKit from `~/Applications`.
2. Sign in to the seats you want, in Terminal: `claude auth login`, `codex login`.
3. Roundtable > Table: pick seats, ask, review the plan, approve the run.
4. Settings > Notifications is off until you switch it on.

## Where things live

- Your data: `local-data/`, `local-config/` and `outputs/` in this checkout, plus the Table's spend ledger in `~/Library/Application Support/BeanieKit/roundtable-registry.sqlite`. Back up all of it:

  ```bash
  mkdir -p ~/BeanieKit-backup
  ditto local-data ~/BeanieKit-backup/local-data-$(date +%F)
  ditto local-config ~/BeanieKit-backup/local-config-$(date +%F)
  [ -d outputs ] && ditto outputs ~/BeanieKit-backup/outputs-$(date +%F)
  cp ~/Library/"Application Support"/BeanieKit/roundtable-registry.sqlite ~/BeanieKit-backup/roundtable-registry-$(date +%F).sqlite
  ```
- During a Table run, BeanieKit keeps the Mac from going to sleep on its own; the display may still turn off. Closing the lid still sleeps the Mac.
- Quitting during a run asks first: **Keep running** (the default) or **Stop run and quit**. Stopping can't be resumed. To finish a run later, press Pause, wait until it has paused, then quit.
- Don't run `just install` while a Table run is going: installing asks the app to quit, and you'd get the question above. Choose Keep running and install later.
- Guardian only moves selected items to the Trash, with Undo. It never deletes or empties the Trash.
- `bash scripts/build-mac.sh run` and `BEANIEKIT_ROOT` open the Classic shell, for development.

## Something wrong?

See "Troubleshooting" in `docs/DAILY_USE.md` (sign-in, CLI not found, Command Line Tools, logs, build cache).

## Developing

`bash scripts/verify.sh`, `swift test`, and the UI suites are listed in `README.md` > Developing. Rules: `AGENTS.md`.
