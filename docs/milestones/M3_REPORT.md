# M3 report: Guardian finished, read-only first

Branch `m3-guardian`, cut from `bk2/workbench` after the M2 merge (`v0.2.0`). Date: 2026-11-28.
Plan: `docs/readiness/READINESS_REPORT.md` section 5, row M3 (gaps G-M7, G-M9; acceptance A8, A14), and `docs/GUARDIAN_NEXT_PLAN.md` sections 1 and 2. Owner decisions: the 2026-11-23 "same rules" entry and the 2026-11-28 rule 4 wording in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`.

## What changed

| Area | Change | Files |
|---|---|---|
| AGENTS rule 4 (D11) | New wording approved as written in chat: no permanent deletion; the one exception is the owner-approved Trash move with Undo | `AGENTS.md`, decision record |
| Same rules for every project | The name-based project exclusion and its picked-folder exception are gone. The guard it gave, that review output is never a duplicate's kept copy, now covers the owner-picked export folder in every project | `guardian/storage_review.py`, `storage_batch.py`, `storage_batch_cli.py`, `storage_move.py`, tests |
| Removal texts (G-M7, A14) | The dock no longer says "Removal stays disabled" under a Trash flow. The Workshop footer, scan coverage, the `storage_batch` docstring, STORAGE_SAFETY and FEATURE_STATUS describe the Trash-with-Undo flow the code runs. Archive-plan texts that say removal is disabled are still true there and stay | `BKButlerDock.swift`, `WorkshopDashboard.swift`, `StorageReviewView.swift`, docs |
| No 500-file limit | The selection lives in the recovery journal (`selected` table): `pick` per page, `select` per search and kind, `apply <run>` takes the selection. `progress` reads the journal without the lock, so the app shows "Moved X of N". Cancel stays available | `guardian/storage_batch_cli.py`, `StorageReviewView.swift`, tests |
| Folder discovery, read only | `guardian/storage_folders.py` lists whole folders in `~/Code`: caches, review output, checkpoints, project copies, with sizes (upper bounds), reasons, confidence and a held-back list. Storage review shows it under "Folders in Code", with "Show in Finder" only; nothing moves | `guardian/storage_folders.py`, `macOS/BeanieKit/StorageFoldersView.swift`, `tests/test_storage_folders.py` |
| Sample lab and Diagnostics (G-M9) | Hidden from the Guardian screen unless Settings › Developer › "Show Guardian sample lab and diagnostics" is on, or help opens them | `GuardianLabView.swift`, `BKGallery.swift`, lab UI test |

## Folder discovery rules

A folder is never listed when it holds a Git-tracked or staged file, a source or document type (outside caches), a nested repository, the keep marker, or a protected path. Review output and checkpoints are also never listed when the folder or a folder above it has a protected name (assets, source, references, backup, baseline, final and the rest of `storage_review.PROTECTED_WORDS`). Worktrees and submodules, whose `.git` is a file, never take part in copy matching. If Git can't be read, the folder is held back with that reason, never listed.

| Group | Needs |
|---|---|
| Caches | Exact names: `.build`, `DerivedData`, `node_modules`, `__pycache__`, `.pytest_cache`, `.godot/imported` |
| Review output | An output name (artifacts, renders, captures, review, playblasts; not "exports" or "recordings" alone) and at least 80% of bytes in generated types |
| Checkpoints | A checkpoint, recovery or snapshot name and at least 80% of bytes in generated types or model and state binaries |
| Project copies | A repository at least 90% identical (tracked blobs) to another. The copy must be clean, with no stash, and every branch and tag commit must exist in the original; otherwise it is held back. Ignored files, which Git never compares, are named and drop the confidence to low |

Only the outermost matching folder is listed. Anything changed in the last two days is flagged and marked low confidence.

The scanner was written by a cheaper subagent from a precise brief. I reviewed it before taking it and tightened three things: stashes and tags, ignored files in copies, and content rules for checkpoints.

## Acceptance

| Id | Criterion | Result |
|---|---|---|
| A8 | Folder discovery works on temp roots | 24 Python tests, including an invariant that no candidate holds a tracked or source file |
| A8 | No 500-file cap in the journal flow | 2,000-file test: select all, deselect a page, kill the apply partway, undo all, every file back. Passed 5 of 5 runs |
| A8 | No hard-coded project names | `git grep -il private project -- '*.py' '*.swift'` is empty |
| A8 | Home mode can't open under a fixture variable | `GuardianHomeAccessTests` (M1) and creative test57 |
| A8 | No "Removal stays disabled" next to the Trash flow | Dock text changed; creative test04 checks the new hint |
| A8 | A supervised real-home scan, with the owner present | Done on 2026-11-28 with the owner present, on the folders the owner chose; see the next section |
| A14 | Docs match behaviour | AGENTS rule 4, STORAGE_SAFETY and FEATURE_STATUS describe the same flow |

## Results

| Check | Command | Result |
|---|---|---|
| Python | `python3 -B -m unittest discover -s tests -q` | 386 tests OK |
| Swift | `swift test` | 733 tests, 1 skipped, 0 failures |
| Repo gate | `bash scripts/verify.sh` | pass: preflight, manifest, 386 Python tests, 28 scripts `bash -n`, Swift parse |
| Guardian UI suites | `bash scripts/test-<suite>-ui.sh` for guardian-lab, guardian-restore, guardian-copy, guardian-failure, archive-plans, guardian-batch | 16 of 16: lab 3, restore 3, copy 3, failure 3, archive plans 3, batch 1 |
| Creative 04 and 57 | `bash scripts/test-creative-ui.sh -only-testing:…/test04… -only-testing:…/test57…` | 2 of 2 |

## Supervised home scan — 2026-11-28

Owner present. Scope chosen by the owner: `~/Code` whole folders, `~/Downloads` files, `~/Documents` as kept copies only, and review exports in `~/Code` (cutoff: this week). Claude ran the read-only scanners from the terminal: `storage_review.py --scope Downloads --scope Documents --scope Code --age before-this-week` and `storage_folders.py --root ~/Code --json`. Nothing was selected, moved or trashed, and no journal was written. Raw output stayed in the session scratchpad. Only counts and sizes are recorded here.

| Run | Result |
|---|---|
| File-level scan | 6 s, 0 errors. 0 items in every kind (duplicates, review exports, recordings, installers, archives, organize). 15 projects scanned, including those the old name-based exclusion skipped; their media is counted and none is offered |
| Folder scan, run 1 | Failed: `process_host.py` did not allow `storage_folders.py`, so the app's button would have failed too. **Fixed**, with a test that runs the scanner through `process_host` |
| Folder scan, run 2 | 8 s, 0 errors. **Two wrong kinds of row**: 4 Git worktrees listed as project copies, and 2 `Exports` folders of an asset pack inside `source_assets` listed as review output. **Fixed**, with a regression test for each, as described in the rules above |
| Folder scan, run 3 | 4 s, 0 errors. 5 cache folders, up to 5.5 GB in all: `.build` of this repo (changed today, so low confidence) and of four of its worktrees. 0 review output, 0 checkpoints, 0 project copies, 0 held back |

## Remaining risks

- **Folder moves are not built.** Folder discovery only lists. Trashing a whole folder needs the journalled folder move from the plan, and its own tests.
- **Worktrees are not shown at all.** Several projects in `~/Code` are worktrees with uncommitted changes and 3–4 GB each. They are correctly not "copies", but a later slice could list them as their own group with their Git state.
- **Project-copy sizes leave out `.git`**, and APFS clones can share space, so sizes are upper bounds.
- **Each checkbox toggle starts a short worker call.** Clicking many single rows is slower than before. "Select all" and "Select page" are one call each.
- **The Trash helper is found in the checkout** (`.build/BeanieKit.app` or a packaged `BeanieKit.app` next to `guardian/`). A copy of the app in `~/Applications` still works while the checkout's build exists.
- **A killed apply can leave a hot journal** that the lock-free progress read cannot open. The app then shows no count until the next normal command, which recovers it.
- **The `private-project` project profile** stays in `configs/project_profiles.json`, which is your config. The public scrub (M4) decides what happens to it.

## Next owner decision

Merge `m3-guardian` into `bk2/workbench` and tag `v0.3.0`. Next in the plan is M3b, temp-file cleanup designed and tested only (D12). It needs your answers to the open questions in `docs/GUARDIAN_NEXT_PLAN.md` section 3: which locations go on the list, and how old scratch and Codex work folders must be.
