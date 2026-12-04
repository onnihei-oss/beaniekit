# Storage review integration

Implemented in the v1.44 candidate on 22 November 2026.

Open Storage Guardian → Storage review. Select Downloads, Documents and Code as needed, choose the review-media age, then scan. An optional comparison folder extends duplicate matching within the local home folder. Every result has a Finder action. Duplicate results also show the retained copy.

The scanner compares complete SHA-256 data hashes and resource forks after filtering by size and sampled content. Symlinks, hard-linked removal candidates, cloud placeholders, protected packages, keep tags, keep markers and recently created downloads are excluded. Code candidates require a recognised review-export path and a successful Git-index check. A private project paths are excluded in keeping with the owner's earlier scope.

Installers require inspection. An installed app does not prove an installer is disposable. Moving documents within the SSD changes organisation, not free capacity. Allocated-byte totals are estimates of matched file storage. APFS clones, snapshots and Trash prevent a reliable promise about recovered space.

## Local AI decision

Use the already available Qwen 3.5 9B model through Ollama. This is a practical default for Finnish/English filename classification on this Mac, without another model download. It has not been benchmarked against every available model. The 4B variant is a future lower-memory option if measured latency or memory pressure warrants it.

The model receives bounded filename and folder-name lists. It selects from validated folder IDs and can abstain. Folder renaming is a separate explicit action for a direct document-only child of Downloads or Documents. Both operations return suggestions for review. The client uses loopback directly, rejects remote model metadata, validates structured output and ignores HTTP proxy settings.

Primary references consulted
- https://docs.ollama.com/capabilities/structured-outputs
- https://ollama.com/library/qwen3.5

## Delivery boundary and remaining plan

This version integrates inspection and AI advice. File deletion, moves and renames are pending. The existing Guardian safety contract requires verified recovery before source removal.

The next implementation should save immutable selections and identities, verify original bytes immediately before each action, preserve recoverable originals and append recovery receipts. A separate review should show exact proposed moves or Trash actions, conflicts and actual recovery status. It must support interruption, partial completion and safe restore without overwriting newer files. Permanent Trash emptying should remain an explicit owner operation.

Before enabling removal, exercise interrupted operations, changed files, missing keepers, full disks, permission failures, rename collisions, symbolic-link swaps and restore conflicts on disposable fixtures. A same-SSD recovery folder retains the space until the owner completes the grace period, so space estimates must reflect that.

## Validation

Native SwiftUI build succeeded. Eleven scanner regression tests passed, covering scope, exact duplicates, resource forks, protected files, links, private project exclusion, Git-tracked media, age safeguards, changed files, destination collisions, invalid AI choices and remote model rejection.

Commands
- python3 -B -m unittest discover -s tests -p test_storage_review.py -v
- BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX=1 bash scripts/build-mac.sh build

The wider existing test suite failed in its baseline AutoTeam tests before this integration. A later focused existing Guardian/ScriptRunner/Workspace run executed 58 tests with 35 failures, mostly in the existing archive and sample recovery workflows. This development build is not release-certified.

## Changed source

- guardian/storage_review.py
- macOS/BeanieKit/StorageReviewView.swift
- macOS/BeanieKit/GuardianLabView.swift
- scripts/process_host.py
- tests/test_storage_review.py
- docs/STORAGE_REVIEW.md

The app uses its adjacent BeanieKit source/runtime folder. Keep the complete folder together. This is a local development app and has not been notarised.

Native UI verification completed a scan of Downloads, Documents and Code and displayed 828 duplicates with about 1.77 GB of allocated bytes, one installer and seven organisation candidates. Local Qwen inference successfully reviewed ten filenames. That test exposed speculative filing suggestions, so application-managed folders were removed from the choices and financial folders now require explicit invoice/receipt evidence. AI suggestions still require human review.

The 18 existing Python Guardian tests, ten Swift process-runner tests and seven Swift workspace tests also passed. Nested duplicate matches are presented separately because asset references can depend on identical files at different paths. The distributable excludes historical QA media, build caches and private local-data. The working source copy retains historical QA material.

A second native scan with the stricter model prompt completed successfully and abstained on ambiguous filenames. The direct shell's local-model connection was permission-blocked, while the app's normal local inference path succeeded.

## First recovery milestone

Storage review now shows scan roots, the effective cutoff and per-project review counts. Choose a review folder inside a Code project to include its eligible exports. Result search includes rows beyond the former 1,000-item cap, subject to the process output budget. Review media is grouped by export folder and supports Quick Look.

An individually approved loose document can move into an existing rule-matched Documents folder. The move uses a same-volume exclusive rename and a local SQLite recovery journal. Open Storage review again to locate and undo the last move. A restore conflict preserves both files. The journal lives in the user's Application Support folder.

The native development build and 99 Python tests passed, including an abrupt process exit after rename, destination and restore collisions, and a fixture with more than 1,000 review rows. The legacy Swift archive and recovery failures remain unresolved. Installer removal, duplicate removal, Code removal and folder renames remain previews.


## Current development build

Use **Document move history** to reopen and undo a specific filing action. A reviewed loose document can be renamed in Downloads. The filename must keep its extension and have a distinct, available name. When a suggested Documents folder is missing, the filing confirmation explicitly offers to create it. Undo restores the document and retains the destination folder and any files subsequently added there.

Review exports and installers offer **Check saved recovery**. It rechecks the source, saved copy and test restore. With a valid archive grace setting and a saved verification timestamp, Storage Review shows when the grace period ends. The result is a preview. Approval and fresh verification at execution are still required for cleanup. Installer version labels come from filenames when a version is present.

The latest development ZIP passed the extracted storage and restore worker suites. Ordinary duplicate, export and installer removal, whole-folder organisation, and the real Trash round trip in the packaged UI remain pending. See GUARDIAN_HANDOFF.md for the current evidence.


## Duplicate cleanup in the ordinary screen — 22 November 2026, evening

Storage review has a **Duplicate cleanup** box. It finds files directly inside Downloads that are exact copies (bytes and resource fork) of a file kept in Documents, Code or an added comparison folder. Nothing is selected by default. Selected files move to the macOS Trash under their own names after one confirmation; each kept copy is checked again just before its duplicate moves. **Cleanup history** restores one file or a whole run while the items are still in Trash. BeanieKit never empties the Trash, and space is freed only when you empty it yourself. Full Disk Access is not required.

The owner approved this case on 22 November 2026 (see DECISIONS_AND_OPEN_QUESTIONS.md). Duplicates inside folders, review exports and installers are still preview-only. Verified so far with fixtures, a throwaway file through the real Trash and the automated suites; the screen itself has not yet been driven end to end. See GUARDIAN_HANDOFF.md.


## Cleanup of files without another copy — 22 November 2026, late evening

The box is now called **Cleanup** and finds five kinds of files: exact duplicates in Downloads (a kept copy exists), old review exports in projects under Code, videos in folders you add as recordings folders, and installers and archive files directly inside Downloads. The last four have **no other copy**. The owner approved moving selected ones to Trash without an archive on 22 November 2026 (see DECISIONS_AND_OPEN_QUESTIONS.md).

Set the review-export age and, if needed, the project review folder before pressing **Find files to clean up**. Nothing is selected by default. Use the Show filter, Select all, Select page and Clear selection; the line under the review button always shows how many files and how much space are selected. The confirmation says how many selected files have no other copy. A review export that became tracked or staged in Git since the scan is skipped. Files keep their names in Trash and can be restored from Cleanup history until you empty the Trash; after that, files without another copy are gone. A cleanup handles up to 500 files at a time.

Files without a kept copy are pinned by identity (volume, file number, size, modification time) and are not hashed, so large recordings are quick to process.
