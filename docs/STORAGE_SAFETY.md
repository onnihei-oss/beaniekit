# Storage Guardian — safety contract and test plan

## Current rule — 2026-11-28

AGENTS.md rule 4, reworded with the owner's approval on 2026-11-28, is the short form of this contract: Guardian never deletes permanently, and the one exception is the owner-selected, confirmed, journalled Trash move with Undo for the kinds below. Since M3 no project is excluded by name (owner decision of 2026-11-23): every project gets the same protection, and tracked files, source files and protected folders are never offered. Review output, including anything in the owner-picked export folder, is never counted as the kept copy of a duplicate.

## Owner-approved Trash cleanup — 2026-11-22

Two owner decisions of 22 November 2026 (quoted in `DECISIONS_AND_OPEN_QUESTIONS.md`) narrow the removal-disabled statements below. Individually selected and confirmed files may be moved to the macOS Trash by the app in these cases only: exact duplicates in Downloads with a re-verified local kept copy; and, without any copy, review exports under Code, videos in owner-added recordings folders, and installers and archives directly inside Downloads. Every move is journalled before it happens and can be undone from the app until the owner empties the Trash. The app never empties the Trash, never deletes permanently, never runs on a schedule and never selects files itself. Everything else in this contract, including the archive, restore-test and grace requirements for any other removal and all server operations, is unchanged. Statements below that say removal is disabled or eligible bytes are zero describe earlier milestones and the older archive-plan path.

## Approved project apply, backups and rollback — v1.42, 2026-10-27

A saved staged multi-file Work candidate can now be applied to its selected project after a fresh exact-folder choice and separate one-use review. All selected inputs, candidate, task and destination identities are rechecked. Verified original copies and prepared replacements are sealed before any source change. Project-local backups and append-only recovery journals live in `.beaniekit-work/<action UUID>`; no earlier versions are removed. A separate fresh-folder review restores recorded originals and moves created files into retained rollback storage. Current-file and backup verification is available after reopening. Reopening grants no authority, resumes no action and does not automatically inspect the project folder.

This first slice supports local APFS, existing parent directories and owned single-link bounded UTF-8 files with supported mode/group/extended attributes. It refuses later edits, links, unknown destination occupants, protected/settings/app-bundle paths and unsupported ACL/flags. The bundle is not atomic: brief missing-path intervals and partial failure are possible; pause other editors. Recovery requires a fresh review, and conflicts require owner resolution. Same-volume backups are not independent redundancy. Generated-code Run, arbitrary commands, dependency installation and Guardian removal remain disabled.

Actual evidence and limitations: `qa/WORK_APPLY_REPORT.md`. No live model call, added API spending, global setting change or owner runtime migration. This section supersedes earlier source-apply-unavailable statements only for saved staged multi-file candidates under these restrictions.

**Non-negotiable:** no automatic permanent deletion in development versions. There is no emergency cleanup mode that ignores safety checks. Agents never select a folder and delete it based only on a natural-language judgment.

## Three separate functions

1. **Organizer:** categorize older files in Downloads and propose reversible moves to a user-selected target (default 7-day age filter). Moving files does not reclaim SSD bytes. Preserve filenames and resolve collisions without overwriting. Do not move partial/in-progress downloads, symbolic links or hard-linked files.
2. **Media archive:** identify video captures only in explicitly allowlisted roots, older than a chosen minimum (initial proposal: 14 days). Upload to independently configured Rclone destination, read fresh remote bytes to verify checksum, record manifest and an actual restore test. The original remains untouched by archiving. The archive may need separate server retention and backups.
3. **Project backup:** versioned encrypted Restic backup of carefully selected project directories. Archive and backup have distinct integrity, retention and restore semantics. Do not assume a Restic backup makes destructive project cleanup safe.

## Safety-state machine

`unseen → scanned → eligible_preview → approved_for_archive → uploaded → remote_hash_verified → restore_verified → grace_elapsed → eligible_for_user_review → manually_approved_for_removal → removed → audit_recorded`

Blocking conditions at *any* stage: no credentials, server unreachable, repository/remote missing, disk full, file open or recently changed, source hash changed, path outside allowlist, symlink/hardlink, ownership/permission mismatch, poor restore evidence, snapshot still needed, active project/source file, protected home folders, unknown extension, filename collision, mismatch in remote path, incomplete receipt, low confidence, user canceled.

## Protect by default

- Source trees (`.git` repos, scripts, scene files, plugin code, license files) and all unrecognized/unknown file types.
- Original audio recordings, stems, multisession DAW data, artwork masters, Blender sources, textures, original camera media, photos/Immich and user documents.
- Everything under `~/Library` and `/System` unless a narrow, manually reviewed cache rule is implemented and tested separately.
- Any file used by an ongoing process or modified within safety window; symlinks, hardlinks and targets outside explicitly selected roots.
- Any configured archive directory inside another watched source directory (prevent recursive/archive-loop behavior).

## Backups and deletion are different

**Verified upload ≠ recoverable backup.** It may live on the same server/disk, be overwritten, suffer silent corruption or inherit bad retention. For an archive, verify actual remote readback and test restore. For irreplaceable data, use a second copy on independent storage and documented recovery procedures. The app must not present a green 'safe to delete' based on `rclone copy` exit code alone.

**Trash is not permanent cleanup.** Finder Trash is reversible but often does not free space until emptied. A deletion UI should show 'queued for Trash' separately from 'actually reclaimed'. Do not auto-empty Trash.

## Acceptance matrix (temporary fixtures ONLY)

| Case | Required behavior |
|---|---|
| One old `.mp4` inside capture allowlist | Preview/archivable; no local removal |
| Same file outside allowlist | Never touched |
| Symlink pointing inside/outside root | Never followed or mutated |
| Hardlinked candidate | Not eligible |
| Changed file between preview and action | Cancel and require new scan |
| File under minimum age | Ignored |
| Remote destination offline or bad auth | Abort; local untouched |
| Remote data checksum mismatch | Block prune; log error |
| Partial upload / network drop | No verified receipt; local untouched |
| Remote bytes verify but restore fails | Block prune |
| Filename collision | Unique non-overwriting path or abort |
| Protected project source/personal photos | No suggestions to remove |
| Missing manifest or receipt | Block prune |
| Grace period not elapsed | Block prune |
| User cancels or never authorizes | No changes |
| Disk at critical free space | Warn and propose; do not emergency delete |
| Archive is already within watched folder | Reject overlapping source/destination |
| Downloads organize on an installer already in use | Skip recent/in-use and respect review |

## Practical staged implementation

- **Stage 1:** explainable read-only scans, storage calculations and file recommendations; safe preview lists, no scheduling.
- **Stage 2:** reversible Download moves in fixture folders; explicit user approval; undo tracking.
- **Stage 3:** server archive to test destination; remote readback hash and *restore proof*; audit receipts.
- **Stage 4:** scheduled read-only scans, optional notifications and owner-approved archive policies. Never background delete.
- **Stage 5 (separate approval milestone):** design whether any permanent deletion is ever appropriate; require final independent safety review and tests. Default stays manual.

## Home-server onboarding — unknowns to collect locally

1. Archive destination method: SSH/SFTP, SMB mount, WebDAV, or Rclone remote? No guessing.
2. Server path, permissions, quota, free space, backup redundancy, retention and offline recovery.
3. Whether the media archive is backed up independently of Restic project backups.
4. Which specific local capture folders, exports, Downloads destinations and projects are in scope.
5. Preferred grace periods, restore tests and notification times.

Do not store passwords or tokens in a repository JSON file or Roundtable brief. Use Keychain/appropriate secure system facility. The existing Guardian CLI is a **prototype** and must not be considered approved for unattended production filesystem operations without full Mac/server testing.

## Sprint 0 enforcement (2026-10-23)

The earlier CLI deletion implementation did not enforce this contract's restore requirement. It has been removed from the exposed prune flow. `prune-verified` preview returns zero eligibility; **every Guardian `--apply` entry point raises before any action**, even with the old deletion phrase and a plausible manifest. Archive/Restic helpers are retained as unvalidated source, not enabled features.

`scan-folder --path ABSOLUTE_FOLDER --kind downloads|captures` needs no home configuration and writes no config/manifest. The saved-plan GUI now uses the related metadata-only `plan-folder` path described below. `init` creates empty scan roots and no longer changes permissions on existing parent directories.

The walker opens every root component and child directory with `O_NOFOLLOW`, inspects files through pinned directory descriptors, skips nonregular/hardlinked files, configured projects, source markers and library packages, and rejects protected roots and their ancestors. Known source markers are probed by descriptor before capped enumeration. Directory-entry and depth limits produce explicit errors. A concurrent rename can make a displayed preview path stale; previews are never executable action receipts. No open-file detection or production action-time verification is claimed.

Downloads proposals are restricted to old installers and archive files; documents, pictures, original audio/video, source and unknown types are protected. Capture proposals require selected roots and age checks; old receipts are labeled legacy, not freshly verified or restore-safe. `removal_eligible_bytes` is always zero.

Fixture coverage now includes replaced roots, symlink ancestors, nested project/library folders, hardlinks, late project markers beyond a directory cap, implicit/relative paths, source integrity and mutation blocking. None of this replaces future server failure, fresh-byte and restore testing.

## Saved scanner previews (2026-10-24)

`plan-folder` reuses the same protected descriptor walker with a 200-observation cap and no content reads. It accepts one explicit source and an optional existing destination, rejects overlap, checks destination names through no-follow descriptors and stops at nested filesystems. Recent/in-progress/unknown files remain protected. Metadata candidates are never executable receipts: missing content hashes, active-use checks, server/recovery policy and restore proof remain blockers. No copy, move, upload, repair or removal command is exposed by this path.

The native UI saves only an exact reviewed immutable snapshot into a bounded optional SQLite table. The snapshot hash authenticates the local observation, not source-file content. Opening history performs no source/destination access. A separate explicit confirmation allows a fresh metadata scan and saves only a separate matching/changed/unavailable result, with revision-conflict checks; it never overwrites the original observation. No run ticket is created or persisted. Removal eligibility and reclaimed storage remain zero. This is separate from the existing synthetic copy/hash/restore lab. Actual fixture and native lifecycle evidence: `qa/GUARDIAN_ARCHIVE_PLANS_REPORT.md`.

## Separately approved local-copy trial (2026-10-24)

An additional explicit one-use review can now authorize a bounded local copy of the exact candidates in a saved plan. It does not change or execute the preview itself. The reviewed destination is a new `BeanieKit-copy-UUID` subfolder of the chosen existing root; creation is exclusive and a retained folder consumes that attempt even if no complete receipt was written. There is one attempt per saved plan, enforced atomically with the exact plan revision/hash/spec check before dispatch. Cancel/dismiss/input/load/open changes revoke the in-memory review; no ticket is persisted.

The worker reruns the protected scanner, pins no-follow directory/file descriptors, checks ownership/device/identity, hashes approved sources before effects and refuses changed/conflicting/incomplete plans. Limits: 1–50 files, at most 16 MiB each/64 MiB total, 32 KiB encoded spec, 45 seconds per process phase and bounded output. Existing source hardlinks/symlinks/FIFOs and nested mounts are refused. New files use exclusive creation. Failures/cancellation retain originals, partial copies and any receipt; there is no delete/overwrite/retry/repair path. Original permissions/timestamps/xattrs are not copied; this trial verifies bytes only.

A separate read-only verification phase requires the exact expected file tree, stable source/copy identities, independent full SHA-256 equality and a receipt bound to this job, spec and destination identity. A copied result is not verified. Interrupted/unknown checkpoints never auto-resume on reopen; a separately confirmed existing-copy check may prove complete bytes or report failure without writing files. Local SQLite writes record outcomes only. Verified local copies are not proof of inactivity, server durability, restore, redundancy, retention or removal eligibility. Removal/reclaimed bytes remain zero. Actual sample test/native evidence: `qa/GUARDIAN_COPY_REPORT.md`.

## Separately approved saved-copy restore trial (2026-10-24)

A verified saved-plan copy may now be restored only after a separate explicit read-only preparation and exact native one-use review. Preparation hashes the frozen copy and receipt, checks the chosen existing recovery target and freezes copy root/receipt and target identities. It never reads the original source; the original name/identity only guards against recovery overlap, including renamed original trees. Cancellation, dismissal, navigation, changed inputs, load/open and superseding preparation revoke the review. Preparation creates no job or recovery files.

Approval covers a fresh restore UUID, newline and exact specification bytes; it is consumed before asynchronous dispatch. The SQLite actor atomically requires the exact verified copy revision/evidence and a unique attempt per copy. A running checkpoint is saved before writes. The worker rechecks all copy/receipt evidence and target identity/capacity, then exclusively creates `BeanieKit-restore-UUID` and its relative files. Partial folders are retained and consume the attempt. Independent verification requires exact files, frozen hashes/lengths/identities and a receipt bound to restore ID/spec/recovery root. Restored and verified are distinct states.

Limits are 50 files, 16 MiB each, 64 MiB total, 64 KiB UTF-8 spec, 64 KiB receipt, 128 KiB worker reply, 192 KiB persisted record, 20 restore records and 45 seconds per phase. Approval preflights terminal record space. Exact-tree enumeration is bounded before allocating names, also hardening the shared copy helper without changing its default receipt. Paths use no-follow descriptors and ownership/device checks. No overwrites, removal, metadata preservation, partial repair or automatic retry. Reopening reads local records only; running becomes interrupted and can only be reconciled by an explicit read-only existing-recovery check. The original plan and verified-copy result remain historical and unchanged. Failure to save stops later dispatch.

Actual sample proof and commands: `qa/GUARDIAN_RESTORE_REPORT.md`. Recovery content verified on one local volume does not establish server durability, independent redundancy, retention, inactivity, grace windows or removal eligibility. Removal/reclaimed bytes remain zero.

## Boundary-sized samples and failure evidence (2026-10-24)

The v1.14 candidate retains the existing 16 MiB/file, 64 MiB/batch, 50-file and 45-second phase caps. Success is exercised at the byte/count boundaries; +1-byte files/batches, 51 files, 256 MiB and 2 GiB+1-byte sparse captures are rejected before content opens or destination creation. These tests do not enable full-size recordings. Copy review now requires the same 2×batch+64 KiB free-space headroom as dispatch; restore still requires batch+64 KiB. Both recheck at execution. No free-space check guarantees the disk will stay available.

A shared bounded receipt reader handles legal short reads and rejects early EOF or changed identity/length; restored-copy evidence uses the same reader. CLI storage errors distinguish full/quota, denied access and descriptor exhaustion without exposing raw exceptions or granting permission/retry. Native messages explain those causes while retaining originals/partials.

Generated tests really write a 64 KiB prefix before injected ENOSPC/EDQUOT/EIO, zero-write, read failure, worker kill, timeout or Quit. Partial attempt folders remain consumed, incomplete evidence cannot verify, and reopen never dispatches. File/receipt/directory sync failures cannot return automatic success; complete accessible bytes can only reconcile through an explicit read-only check, which is content proof, not power-loss durability. No physical disk is filled and no actual permissions are changed for injected faults. Worker RSS/descriptors are measured in separate bounded sample processes; warm-cache local measurements are not universal memory/performance guarantees or production OS memory limits. Actual evidence: `qa/GUARDIAN_LARGE_FAILURE_REPORT.md`. Removal remains disabled, with zero eligible/reclaimed bytes.


## Roundtable follow-up lineage — v1.28, 2026-10-25

An additive lazy `roundtable_followups` table stores immutable version1 creation provenance (32KB encoded,128 per workspace) beside ordinary schema7 sessions. Source reference/revision/setup validation and child/origin inserts share one immediate transaction; cancellation or either insert failure rolls back both. No update/overwrite of lineage is exposed. Only a complete explicitly selected owner decision plus next question and saved mode/team enter the pristine child. Private source notes, briefs, unrelated decisions and replies are excluded. Encoded/cloud/local bounds are checked without truncation. Origin reads neither inspect files nor grant model approval. A bad origin warns separately from a valid child; opening a changed/missing source never rewrites the frozen origin or discards the child. Guardian source/removal behavior is unchanged.


## Runtime execution deadlines — v1.29

Absolute boot-continuous deadlines and boot identity are hashed into disposable one-use model requests; they are not persisted into session approvals or restored after reopen. Old/missing/expired/different-boot runtime requests are refused. Complete valid late evidence and known usage may be saved, but no later inference, worker staging or success receipt follows. Session schema/payload7, project/follow-up tables and Guardian removal-disabled contract are unchanged. General native process timers/Guardian sleep behavior are not claimed fixed.


## Owner-edited appearance variants — v1.34

Separate additive format1 tables retain immutable owner-authored styles and frozen parent metadata beside existing schema7 sessions. A new insert validates the whole parent hash in the same immediate transaction and cannot overwrite a row. No retained artifact file, model/private brief/response, token claim or approval is copied or executed. Bounds:4096-byte records,16 per parent,64 per workspace. Unknown format, damaged identities, stale/missing parent, duplicates and storage errors refuse writes while retaining existing history. Listing does not recheck artifact files or the current parent.

The native Save action synchronously registers the exact immutable variant in the cached workspace before yielding. Normal Quit waits for that independent local task; live cancellation does not stop it. Failed saves retain their exact value and prevent normal Quit/workspace replacement until explicit retry succeeds or the owner discards unsaved memory. Exact identical-ID/data reconciliation handles an uncertain prior commit without a duplicate insert; conflicting data cannot replace it. No automatic retry, deletion, source apply, compiler, model call, global settings change or Guardian removal is added. Actual evidence and limitations: `qa/LOCAL_APPEARANCE_VARIANTS_REPORT.md`.


## Owner-edited local build attempts — v1.35

Separate additive format1 build tables retain the exact immutable owner variant, newly reviewed current renderer source hashes, optimistic revision and terminal evidence. Bounds:12,288 bytes per record,4 attempts per variant and64 per workspace. Each explicit attempt has a fresh UUID/exclusive folder and separate stage/build approvals. Original variants/model jobs and session schema7 are unchanged. New inserts verify the saved variant under the same immediate transaction; updates freeze provenance and enforce state/revision transitions. No model, response, token count or execution permission is invented or restored.

Failed terminal or interrupted-recovery checkpoints remain in memory, visibly unsaved, and block normal menu/Cmd-Q Quit, workspace replacement and new work. Save result retries persistence only and can reconcile identical uncertain commits. Cancellation checkpoints are independent of the cancelled execution task. Reopening never restarts staging/compilation. Retained preview files and owner origin are rechecked before exact-path app opening; hostile concurrent mutation and abrupt power-loss guarantees are not claimed. Actual evidence and limitations: `qa/LOCAL_VARIANT_BUILD_REPORT.md`. No source apply/install, provider/global settings change or Guardian removal.


## Project-context storage — v1.40

The engine registry is an additive format1, optimistic-revision record in `local-data/roundtable/sessions.sqlite`; at most32 immutable project profiles. Existing profile arrays may only gain entries, never rewrite/remove saved identities. The selected UUID is committed atomically. Schema/session payload remain7. Earlier workspace uses the original store without a project marker; legacy records are not assigned automatically.

Project stores use `local-data/project-contexts/<UUID>/roundtable/sessions.sqlite`, retain no-link/type checks and bind format1 identity in the initial schema transaction. Every reopen checks exactly the expected identity before migration/read. Existing empty, missing, swapped or unknown stores refuse replacement. Explicit New project alone permits initial creation. A failed registry commit can leave an unused, valid UUID store; it is retained for an explicit retry, never automatically removed. Existing artifact paths remain engine-local UUID folders, with scoped source-job lookup required before stage/compile/verification. This is history isolation, not filesystem confinement or an adversarial concurrent-filesystem guarantee.

Busy/unsaved results or Roundtable edits block switching. Controllers freeze before awaits; failed writes resume the exact original state. Successful commit revokes approvals and selected-file capabilities, retires caches and changes source-picker epochs. Only the selected scope reactivates. Unrun task drafts are in-memory only; saved records and selected identity reopen durably. Workshop appearance evidence and Guardian retain app-level scope; project stores reject global appearance linkage. No model, scan, folder copy, removal or new execution permission follows from selection. See `qa/PROJECT_CONTEXT_REPORT.md`.


## Work multi-file artifact boundary — 2026-10-26

This feature does not expand Guardian removal. Only explicitly selected project files are read; no automatic scan. Source paths are relative, no links/hardlinks, bounded UTF-8 bytes and rechecked original identities. New files require explicit absent paths. Candidate writes go to exclusive app-owned `local-data/work-bundles/<UUID>` trees, never the project. Compilation/checks use separately approved `work-checks/<UUID>` trees with exact task/candidate/helper provenance, mandatory input/output hashes and no launch/install. C++ outside-header reads and child execution are checked using generated samples.

Fixed compiler process groups are monitored for memory/time/diagnostics/per-file/aggregate disk usage;384MiB aggregate is a sampled stop threshold and may overshoot between checks. Both workspace and private temporary-storage volumes need headroom and retain a low-free stop. Partial output is retained on failure; no automatic retry/repair or destructive cleanup. Resource limits and deny-default profiles are bounded development checks, not universal hostile-code isolation. Reopen restores evidence, never approval, file capabilities or execution permission.

## Table code context — 2026-12-01 (v0.13.0)

The Table reads only the files or the one folder the owner picks; nothing is scanned on its own. Folder mode lists the picked folder itself, never follows a link, skips hidden folders, `node_modules`, `build` and `DerivedData`, and stops at 5,000 entries, 12 levels and 8 MB read. Each file is read with the Work path's reader (regular files only, no links in any path component, no hard links, UTF-8, at most 128 KB). The shared code is stored with its run in `local-data/roundtable/sessions.sqlite`, and every call's prompt, code included, is written to `local-data/roundtable/team-turns/<run>-<n>/request.json` in the checkout, so a long run keeps many copies. BeanieKit never deletes those folders (rule 4); clearing them is the owner's own step. No file is written to the picked project.

