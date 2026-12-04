# Clear temporary files: safety case for owner approval

Status: **design and temp-root tests only (M3b, D12). Nothing deletes real files.** This page is what the owner reads before giving, or refusing, the separate formal approval that AGENTS rule 4 requires for any permanent deletion. Until that approval is recorded in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`, the engine's delete function refuses to run anywhere but a marked test folder, and no app button or command line verb reaches it.

## What the button would do

It shows a fixed list of locations, every item found there with its size and age, and which items are held back and why. The owner confirms once, and the items not held back are deleted permanently. They don't go to the Trash: freeing space at once is the point of this button (`docs/GUARDIAN_NEXT_PLAN.md` section 3). Nothing runs on a schedule or by itself.

## Locations (owner decision of 2026-11-28)

| Location | Where | Unit | Counts as temporary when |
|---|---|---|---|
| BeanieKit test leftovers | `/private/tmp/beaniekit-*`, `guardian-fixture-*`, `guardian-extracted.*` | each folder | untouched for 1 day |
| Claude session scratch | `/private/tmp/claude-<uid>/<project>/<session>` | each session folder | untouched for 7 days |
| Codex per-chat work | `~/Documents/Codex/<date>/<chat>` | each chat folder | untouched for 7 days |
| Codex runtimes and cache | `~/.cache/codex-runtimes/*`, `~/Library/Caches/com.openai.codex/*` | each entry | any age (rebuildable) |
| Build caches | Xcode DerivedData, SwiftPM cache, VS Code C++ cache | each entry | any age (rebuildable) |

Not on the list, on purpose: `~/.codex/sessions` (chat history), Codex settings, logins and databases, anything in `~/Code` (that is folder discovery's job, and it only moves to Trash), and anything a location's pattern does not name.

Sizes measured read-only on 2026-11-28 (names and sizes only): test leftovers 60 GB in 317 folders, Claude scratch 0.7 GB, Codex work 5.9 GB in 28 chats (9 older than 7 days), Codex runtimes and cache 2.8 GB, build caches about 0.

## When an item is held back

An item is held back, and shown with the reason, when any of these is true. A held item is never deleted, and an unanswered question means keep.

1. It holds a Git repository with uncommitted changes or commits on no remote, or Git can't be read.
2. Outside caches, it holds files that can't be regenerated: source, project, DAW, image-editor and document types.
3. Its name or its parent's has a protected word: baseline, backup, recovery, final, outputs, results, or any of Guardian's protected names.
4. Something in it changed in the last two days.
5. A running process has a file open in it (one `lsof` read). If `lsof` fails, everything is held.
6. It's larger than 20 GB, which is more than temporary data usually is. The 52 GB benchmark copies of 22 November would have been held.

## How a delete is guarded

- **One function deletes:** `clear()` in `guardian/temp_cleanup.py`. It refuses everything unless the target root is a marked test folder: inside the system temp folder, named `beaniekit-temp-fixture-*`, and holding a `.beaniekit-temp-fixture` marker file. Real locations have no marker, so it can't run there.
- **Only approved ids:** it deletes only ids the caller approved that are in the plan, are not held back, and are strictly inside the root.
- **Re-checked just before deleting:** each item is planned again first. If it's now held back, or its size or newest change moved, it's skipped as "changed since the plan".
- **No symlink following:** `shutil.rmtree` is used only where it resists symlink attacks. A link inside an item never leads the delete outside it.
- **A receipt line before and after every item,** flushed to disk. An interrupted run shows exactly what finished. A failure inside an item is reported as "partly deleted", never as success.

## What is tested

`tests/test_temp_cleanup.py`, all on `beaniekit-temp-fixture-*` folders. It covers:
- each location's discovery, including the age rules, missing folders and symlinked folders;
- each hold rule;
- every refusal of `clear`;
- deleting only approved, clear items;
- skipping an item that changed after the plan;
- a symlink whose target survives;
- a permission failure that leaves a "partly deleted" receipt.

## What approval would still need

Formal approval needs its own decision entry. The engine would then need one more small change: a real-location entry point behind the app's confirmation, which shows the total and the held items. That change ships with its own tests, and a first supervised run on the smallest location (Claude scratch), with the owner present.

There is no restore after a permanent delete. Caches and runtimes are rebuilt by their tools. Test leftovers and scratch are by definition not needed. Codex work folders are the one place where the owner's own work could live. That's why rules 1–3 hold back anything with Git work, source or document files, or protected names, and why the age there is 7 days.
