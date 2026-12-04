# Storage Guardian — critical early feature

## Goal
Keep the Mac usable for creative work through explainable organization, verified archiving, carefully approved cleanup and dependable recovery. This is a first-class main tab, not an optional utility at the end of the roadmap.

Sections: **Overview, Organize, Archive & Backup, Clean, Recover**. Present known facts, pending work, exclusions, and useful next actions. The unknown server path, credentials, capacity and retention policy must be configured by the owner; do not infer them from prior conversations or connect automatically.

## What may be automated
After explicit scope/permission setup, scans, stable-file classification suggestions, archive copying, verification, restore exercises and cleanup proposals may run within bounded rules. Downloads moves are separately authorized, non-overwriting and reversible; “organize” is not permission to move active project dependencies.

**Original-file removal is not authorized as an unattended routine.** Preserve the original brief's boundary. Removing/trashing originals requires a preview of exact file identities and an explicit approval tied to that manifest, followed by fresh checks. A future request for unattended removal requires an explicit owner policy change and new tests. This package does not make that change.

Approved cleanup of narrowly identified BeanieKit-owned disposable temporary files can be a different class. Do not reinterpret all Downloads, application caches, models or generated media as app-owned scratch.

## Classification and protection
Start with deterministic rules: explicit root, file type, age, size, completed-write status, known project references, favorites/pins and archive evidence. AI may suggest labels or explain rules; it does not decide that an unknown file is disposable.

Protect project roots, active captures/recordings, source assets, final masters, selected takes, personal documents, photo libraries, installed plugins/models, app bundles/packages, source repos, databases, mounted volume roots and protected paths. Recognize related media/sidecar groups where configured. Files not in the partial project index are not thereby unused.

Do not traverse symlinks, aliases, hardlink relationships or unexpected mount boundaries without explicit design and tests. Do not follow a path that escapes the selected root. Stop on changed file or destination identity. Skip incomplete/cloud-placeholder files, in-use/unstable writes, unknown package formats, unreadable items and unsupported metadata with a visible explanation. Cloud materialization or privileged access is not automatic.

Downloads sorting should prefer suggested destinations and an uncertain-items inbox. Never overwrite a same-name destination. Maintain a move journal and a recovery action that also handles collisions safely. Age and filename alone do not prove duplicate content; duplicate detection uses content comparison and still preserves dependencies and explicit approval.

## Copy, verify, recover, propose, approve
A candidate lifecycle, mapped to existing state machinery:
`discovered → eligible_for_archive → copy_planned → copying → copy_complete → verified → restore_checked → cleanup_proposed → awaiting_explicit_approval → revalidated → approved_local_action → retained_archive`

Every stage can fail or be interrupted. Copy completion is not verification. Restore checked is not cleanup approval.

1. **Capture an immutable plan.** Record rule/version, selected roots, source identities, content/metadata revisions, exclusion reasons, intended destination identity, collision policy, byte estimates and action type. The approval covers the plan hash, not just a folder name.
2. **Preflight.** Verify source stability, grants, destination identity/availability, space and recovery workspace. A disconnected mounted share must not silently fall back to a local folder with the same pathname.
3. **Copy without clobbering.** Use unique staging objects and resumable transfer where supported. Never mirror deletions, overwrite an archive generation, or assume a transport's success message proves byte integrity.
4. **Verify exact bytes.** Bind content hashes and lengths to the source version and the actual archived object. Re-read remote bytes or use a validated trustworthy equivalent with documented limits. Recheck the source for changes. Metadata essential to the relevant format must be included or the item excluded.
5. **Exercise recovery.** Restore the candidate version to an isolated destination, verify its bytes and required metadata, and demonstrate how the owner will locate it. Full coverage of removal candidates is the default; a sampled backup exercise is not evidence that every selected candidate is recoverable. Process candidates in bounded batches; if there is insufficient restore workspace, do not weaken the gate silently.
6. **Apply retention/grace conditions.** Keep a retained immutable/versioned server object under a known policy. Grace is explicit and shown with a timestamp; proposed policy values are not silently accepted defaults. A two-way sync that propagates deletion is not an adequate archive guarantee.
7. **Propose local action.** Show what remains, where, retention, verification/restore times and limitations. The owner selects exact candidates and action. No local modification yet.
8. **Revalidate at execution.** Verify target identity, scope, source revision/hash, archive availability/identity, retention, grants and approval freshness before the approved effect. Handle filesystem race conditions using platform-appropriate safe file operations; if identity cannot be established safely, leave the source intact. A changed file or destination invalidates the relevant approval.
9. **Record outcome and recovery.** Report per-file results, partial failures and observed storage effect. Keep the manifest, archive generation and recovery route. Unknown outcomes require reconciliation, not a retry that might delete a different file.

No broad `rm`, global Trash emptying, sync-delete/prune, bulk model uninstall, or third-party “clean cache” command is enabled by this plan. Production testing uses explicit later authorization; all initial tests use fixture trees and fake/disposable archive targets.

## Archive versus backup
Archiving moves older material out of the working set; backup preserves recoverable versions against loss. A server copy is not automatically an independent backup, especially after removing the local original. Explain the retained-copy count and known protection/retention. Do not describe one remaining copy as redundant protection.

Versioned project backup requires a consistent source view. Copying an active mutable database or a half-written project is not automatically a valid backup. Use the application's supported export/snapshot mechanism where available, or quiesce the relevant process with permission. For live SQLite state, use a supported consistent backup approach rather than blindly copying a single file [S06].

Recovery must remain usable if the Butler model is unavailable. Manifests should support manual navigation to the archive and clearly identify encrypted/credential requirements without storing secrets in them. Test recovery to a new location without overwriting existing data.

## Honest space accounting
Show logical selected bytes, verified archived bytes, local bytes moved to Trash, observed free-space change and uncertain estimates separately. Trash does not immediately free storage [S04]. Filesystem sharing, compression and retained snapshots can affect observed recovery; do not promise exact reclaimed bytes from summed sizes alone.

“Make room for this job” prepares a plan with an explicit target and estimated reserve, using only eligible files. It must never lower protection or retention standards to reach a number. Be clear when a reviewed local action, manual Trash operation, or more archive capacity is still needed.

## Resource and integration behavior
Debounce events; scan only authorized roots; index incrementally; pause/throttle transfer and hashing during recording/playtesting; handle sleep, server loss and cancellation. Never download a model for background classification. Keep optional AI out of the filesystem safety path.

## Required owner-visible completion
Example successful non-destructive run: “12 captures archived and verified. Recovery checks passed. Originals remain on your Mac; review the cleanup proposal.” Numbers are live values, not fixed copy. If a server is unavailable: “Archive paused; originals unchanged.” The Butler must link to the same evidence Storage Guardian shows.
