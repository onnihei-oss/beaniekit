# Storage Guardian: next improvements (plan only)

Written 23 November 2026 after the owner's first real cleanups. **Status 2026-11-28 (M3):** section 1 (no 500 limit, journal selection, progress) and section 2 without the folder move (read-only discovery) are built; see `docs/milestones/M3_REPORT.md`. Section 3 is designed and tested on fixtures only (M3b, `docs/TEMP_CLEANUP_SAFETY_CASE.md`); real use waits for the owner's formal approval. Section 4 and the folder move are not built. The owner's three complaints, in their words: the 500-file limit is bad; having to pick the exact `artifacts` folder is bad and the tool should find the right folders and files inside the whole Code folder itself; temporary files (tmp, Codex tmp) should have a separate button that deletes after one click and a confirmation, and should ask when something in there looks important.

## What the manual cleanup of 23 November showed

Free space went from 34 GB to 99 GB by removing eight things the owner confirmed one by one (log: `local-data/manual-cleanup-2026-11-23.log`). Only one of the eight was something the tool could list, and it was the smallest (5.6 GB of review exports). The other 77 GB were **whole folders**: a recovery checkpoint folder, a project snapshot, an old work folder, test leftovers, scratch folders, a cache. The tool works file by file in a few fixed places, so it cannot see where the space is. That is the main design gap, ahead of anything else below.

## 1. Remove the 500-file limit

**Cause.** The app passes every selected id to the worker as a command-line argument, and the worker caps the list at 500.

**Change.**
- Keep the selection in the journal instead of on the command line: verbs to select or deselect by id, by page, by kind and search, or everything. Apply then means "the selected rows of this run".
- Process in a loop with progress written as lines the app reads while the worker runs (done, total, bytes, current file). Cancel finishes the item in flight and stops.
- No fixed count limit. Guard on what matters instead: free space for the journal, and a visible total before confirming.
- Undo by run, by kind or by folder, with the same progress.

**Verify.** Fixture with 5,000 files: select all, apply, kill the worker halfway, reopen, reconcile, undo all. Compare survivors.

## 2. Find the right folders in Code without being told

**Change the unit from file to folder.** A candidate is a folder, shown with its size, what is inside, why it was picked and how sure the tool is. The owner ticks folders; opening one still shows its files.

**Evidence the scan should combine** (a name alone is never enough):
- **Git:** files that are untracked or ignored in their repository. A folder whose content is entirely ignored or untracked is a strong candidate; anything tracked or staged is never one.
- **Content mix:** share of video, image sequences, logs and other generated types against source types (`.gd`, `.tscn`, `.blend`, `.cpp`, project files).
- **Regenerable caches:** `.godot/imported`, `.build`, `DerivedData`, `node_modules`, `__pycache__`. These can be rebuilt, so they get their own group and the lowest risk rating.
- **Names as a hint only:** artifacts, review, captures, renders, playblasts, checkpoints, baselines, recovery, tmp.
- **Age and activity:** newest file in the folder, and whether a process has files open there.
- **Copies of whole projects:** several project folders with mostly identical content (the survey found eight GAME_PROTOTYPE copies and three graybox copies with the same 14.4 GB of source assets). Report "copy of X, N% identical" by comparing sizes and sampled hashes. Offer the copy as a candidate only when its repository has no uncommitted or unpushed work.

**Groups on screen:** regenerable caches, review output, checkpoints and snapshots, project copies. Sorted by size. Each row states the reason in plain words.

**Honest sizes.** APFS can share blocks between copies, so removing a copy may free less than its size. Measure the private size of a folder where the system offers it and show "frees about X"; otherwise say the figure is an upper bound.

**Private project.** Decided by the owner on 23 November 2026 ("Yes, same rules"): the blanket exclusion and the "pick the exact folder" exception both go away. Every project gets the same protection: tracked files, source types and anything with uncommitted work are never offered.

**Moving a folder.** One rename of the whole folder into Trash, journalled with a manifest of what it held, instead of thousands of file moves.

**Verify.** Synthetic projects covering each case: ignored output folder, tracked media, mixed folder, project copy with and without unpushed commits, cache folder, a folder in use. Check that nothing tracked or source-like is ever listed.

## 3. A "Clear temporary files" button

**What it covers.** A fixed, visible list of locations, each with its own rule:
- BeanieKit's own test leftovers in `/private/tmp`.
- Claude session scratch under `/private/tmp/claude-<uid>/` whose session is not running and has not written for a set number of days.
- Codex temporary and runtime-install folders, and Codex per-chat `work` folders older than a set age.
- Selected rebuildable caches (for example the VS Code C++ cache, SwiftPM and Xcode build folders).

The button shows the total and a short list, asks once, then deletes permanently. Temporary files do not go through Trash; that is the point of the button.

**Asking when something looks important.** Before deleting, every item is checked. An item is held back and shown to the owner, default "keep", when any of these is true:
- it contains a Git repository with uncommitted or unpushed work;
- it contains files of kinds that cannot be regenerated (`.blend`, DAW sessions, documents, source files) that do not exist elsewhere on the disk with the same content;
- its name or its parent's says baseline, backup, recovery, final, outputs or results;
- something in it changed in the last two days, or a running process has files open in it;
- it is much larger than temporary data usually is (for example the 52 GB benchmark copies found on 22 November).

The question names the item, its size and the reason it was held back. The optional local model may add a one-line opinion, but it never decides and never widens what is scanned.

**Verify.** Fixture temp trees for each rule; confirm held-back items survive a "clear" and that an unanswered question means keep.

## 4. Smaller things found while using it

- **Signing.** Every rebuild is a new app to macOS: folder-access prompts repeat, and a new build may be refused Undo for files an older build trashed. A stable signing identity fixes both. Owner decision (it uses the keychain).
- **Permanent delete as a choice.** For large cleanups the owner chose permanent deletion over Trash. Offer it per run, with the total stated and no Undo promised.
- **Free space before and after** on every receipt, measured, not estimated.
- **Receipts.** Collapse long receipts to a summary line per kind; keep problems at the top.
- **Tracked files missing in a project.** On 23 November `private-project-graybox-2026-10-31` had 33 tracked files missing from disk that this work did not delete. The scan could report such projects so the owner can restore them from Git.

## Suggested order

1. Folder-level discovery with Git evidence, read-only at first (section 2 without the move). This shows the owner the real picture and is safe to ship early.
2. Selection in the journal and no 500 limit (section 1), then folder moves.
3. Temporary files button with the "looks important" check (section 3).
4. Signing, permanent-delete choice and receipt polish (section 4).

## Decisions the owner needs to make

Decided already: A private project gets the same rules as every other project (23 November 2026).

- Which locations belong on the temporary-files list, and how old must scratch and Codex work folders be?
- Is permanent deletion acceptable for the temporary-files button without Trash (assumed yes from the request), and as an option for other cleanups?
- Create a signing identity for the development app?
