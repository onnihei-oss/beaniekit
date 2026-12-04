# BeanieKit

BeanieKit is a macOS app I built for my own game, audio and web work. It does three jobs: it asks several AI models the same planning question and helps me compare their answers, it frees disk space without ever deleting anything for good, and it turns decided plans into reviewed code changes. It's written in SwiftUI, with small Python engines behind it, and everything runs on my Mac.

It's a personal prototype, built from source for one machine. It isn't notarized, sandboxed or distributed, and I don't expect anyone else to run it as is. I'm publishing it to show how it's built and tested.

<!-- Screenshot (owner picks): the Workbench window with the rail and Dashboard -->

## What it does

**Roundtable (the Table).** I write a question, pick the seats (Claude and Codex through their own command-line tools on my existing subscriptions, local models through Ollama, optionally OpenRouter models) and approve the exact plan and its worst-case cost before anything is sent. The first round is blind: each seat answers without seeing the others. Then a reviewer and a summarizer see the replies, and disagreement is kept in the result instead of being smoothed away. I record the decision myself. Nothing falls back to an API key if a sign-in fails; the run stops and tells me.

<!-- Screenshot (owner picks): the Table board during a run -->

**Storage Guardian.** It finds space I can free in folders I added: exact duplicates that have a verified local copy, old review exports, recordings, and installers and archives in Downloads. Large folders under `~/Code` are listed read-only. I pick the items, confirm the run, and they move to the macOS Trash. Every move is journalled and can be undone while the item is still in the Trash. The app never deletes a file permanently and never empties the Trash.

<!-- Screenshot (owner picks): Guardian review with a selection and the Undo bar -->

**Work.** A task with acceptance checks becomes a proposed change to a project: shown as an exact diff, checked in isolation, and applied only after a separate review, with backups and a rollback kept in the project.

**Harri** is the activity feed for runs and jobs, with Mac notifications that are all off until switched on.

## Why it's built this way

I wanted the planning help without handing my files or my money to a service I can't see into. So the app uses the subscriptions I already pay for, through the official CLIs, and each live run needs my approval of what will be sent. Data stays in the checkout as SQLite and JSON files. Git ignores them.

Disk cleanup is where a bug costs the most, so Guardian is the most restricted part. The rules are in [`docs/STORAGE_SAFETY.md`](docs/STORAGE_SAFETY.md) and rule 4 of [`AGENTS.md`](AGENTS.md): no permanent deletes, the Trash only, only for the kinds I approved in writing, and Undo for every move. Source repositories, photos, unknown file types and anything in progress are never offered.

Most of the code was written with Claude Code and Codex working as agents under the rules in `AGENTS.md`, in milestone branches that I reviewed and merged. The decision record ([`docs/DECISIONS_AND_OPEN_QUESTIONS.md`](docs/DECISIONS_AND_OPEN_QUESTIONS.md)) and the milestone reports in `docs/milestones/` show what was decided, tested and left open at each step.

## How it's tested

At v0.14.0:

- `swift test`: 813 Swift unit tests (1 skipped).
- `bash scripts/verify.sh`: 453 Python tests, plus a repository preflight, `bash -n` on every script, a manifest check and a Swift parse.
- UI suites (`scripts/test-*-ui.sh`): XCUITest against throwaway fixture workspaces. They need an unlocked, idle Mac and run one at a time.

Tests never call a real model. Provider behaviour is tested with recorded or fake replies, and Guardian's tests run on temporary folders, never on a real home folder. Live runs are checked by hand with cheap models and written up in the milestone reports.

## Build it

You need macOS 14 or later, Xcode (I use Xcode 26 on Apple silicon) and `/usr/bin/python3` from the Xcode command line tools. There are no third-party packages.

```bash
bash scripts/verify.sh                 # preflight, Python tests, script syntax, Swift parse
swift test                             # Swift unit tests
bash scripts/make-dev-app.sh release   # builds .build/BeanieKit.app
```

The app signs itself with a self-signed "BeanieKit Dev" certificate if there is one, otherwise ad-hoc. It looks for its engines and data in the checkout it was built from. The live seats need `claude` and `codex` installed and signed in. [`docs/DAILY_USE.md`](docs/DAILY_USE.md) covers install, data and troubleshooting.

## Developing

Read [`AGENTS.md`](AGENTS.md) first; it maps each folder to the docs to open before changing it. Run `scripts/check --fast` before calling work done. After adding or removing tracked files run `python3 -B scripts/update_package_manifest.py`. The UI suites are `bash scripts/test-workbench-ui.sh` plus the per-area `scripts/test-*-ui.sh` scripts; set `BEANIEKIT_KEEP_WORKSPACE=1` to keep a passing run's workspace.

| Folder | What's there |
|---|---|
| `macOS/BeanieKit/` | The SwiftUI app |
| `Sources/BeanieKitCore/` | Swift core: storage, provider calls, the Table run engine |
| `roundtable/`, `guardian/`, `creative/`, `toolbox/`, `webstudio/` | Python engines, run through `scripts/process_host.py` |
| `scripts/` | Build, check and UI test scripts |
| `tests/` | Swift unit tests, Python tests, native UI tests |
| `docs/` | Design, safety contracts, decisions, milestone reports |

## Limits

- Tested on one Mac. Nothing here is a release.
- Dark interface, English only.
- Image and video generation (Studio), server archives and deployment aren't built.
- The Claude and Codex seats depend on how those CLIs behave today; an update can break a seat until it's fixed here.

## Licence

MIT, see [`LICENSE`](LICENSE).

The Butler and Harri art was made with AI image tools. The Atkinson Hyperlegible fonts are under the SIL Open Font License; their licence files are beside them.
