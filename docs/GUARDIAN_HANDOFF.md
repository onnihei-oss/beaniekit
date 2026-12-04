# Storage Guardian handoff

## Resume here

_Left out of the public copy: a survey of the owner's disk._

## Pass of 23 November, early morning EET

_Left out of the public copy: a survey of the owner's disk._

## Pass of 22 November, about 23:00 EET

Adds to the notes below.

**Owner's first real run happened** (old build): the journal shows one run of 13 duplicates from Downloads, 12 in Trash and 1 restored with Undo. The owner reported "it seems to work".

**Second owner decision recorded** (`DECISIONS_AND_OPEN_QUESTIONS.md`, 2026-11-22): selected review exports under Code, videos in owner-added recordings folders, and installers and archives directly in Downloads may go to Trash **without any copy**. `STORAGE_SAFETY.md` has a matching section at the top.

Implemented for that, plus the owner's two UI requests:

- **Engine** (`storage_batch.py`): entries without a keeper (`(source, None, kind)`), per-receipt `kind` and `source_root` columns (migrated in place), owner-selected source folders in the home scope, Downloads still limited to loose files. Files without a keeper use an unhashed identity proof (device, inode, size, mtime) via `storage_move.matches`, so large recordings are not read.
- **Scan** (`storage_review.py`): new kinds `archive` (loose Downloads archives) and `recording` (videos in `recordings=` folders).
- **Worker** (`storage_batch_cli.py --home`): options `scopes, compare, age, export_folder, recordings`; scan returns all five kinds with per-kind totals; `page`/`all` take an optional kind; `all` returns up to 500 ids for Select all; at apply, a review export that is now tracked or staged in Git is skipped.
- **Screen**: box renamed Cleanup, placed after the age and review-folder controls; recordings folders; Show filter by kind; Select all / Select page / Clear selection; always-visible "N of TOTAL selected · SIZE"; Review button and that line sit above the list (below a long list the button was unreachable, which the UI test caught); confirmation states how many selected files have no other copy.

Evidence: storage 47/47 (includes 12 new scan tests and a keeper-less engine test), `test_guardian*.py` 83/83, focused Swift 58/58 (`.build-fresh/guardian-swift-after2.log`), native UI test passing in both variants on the final build (`.build-fresh/ui-run-native.log`, `ui-run-simulated.log`). **Not verified:** a real home scan with the new categories, the Show filter and Select all in the running app, and keeper-less items through the real Trash helper from the app (the helper path is the same as for duplicates; the fixture UI test only covers duplicates).

**Builds and macOS privacy:** each rebuild is ad hoc signed, so macOS asks for folder access again (seen: the new build's first history call blocked in `getxattr` until the owner answers). For the same reason a new build may be refused Undo of files an older build trashed. The build that did the owner's real cleanup is kept as `.build/BeanieKit-previous.app`; use it to undo those 12 files if the new build cannot. A stable signing identity would end both problems and is an open owner decision.

Retained in `/private/tmp`: `guardian-fixture-*` folders from failed UI runs today (nothing was moved in them) and the earlier ones listed below.

## Pass of 22 November, about 21:30 EET

This note adds to the 20:50 note below, which still describes the code.

**Native UI test now runs and passes, both variants**, from a fresh ZIP extraction: `BEANIEKIT_SCRATCH=.build-fresh BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX=1 bash scripts/test-guardian-batch-ui.sh --native-fixture` (real macOS Trash; log `.build-fresh/ui-native.log`) and the same without the flag (simulated Trash; `.build-fresh/ui-simulated.log`). Journey: scan → select three of four → confirm → Trash → quit → relaunch → Undo → all four copies and the keeper back in place. The old "exit 133" did not occur outside the Codex sandbox. What had to change:

- Xcode's test runner is sandboxed: it cannot write outside its container and cannot read `~/.Trash`. The script now stages the fixture in `/private/tmp/guardian-fixture-*` and removes it only after a pass; the test only reads it, and in native mode it trusts the worker's own Trash verification instead of reading Trash.
- On this MacBook the confirmation buttons also exist in the Touch Bar, so the test clicks `app.windows.buttons[...]`.
- SwiftUI text exposes its string as `value`, so the receipt check matches label or value.
- `tearDown` terminates the candidate; a leftover instance with the same bundle id made the next launch fail ("does not have a process ID").
- `scripts/build-mac.sh` and `make-dev-app.sh` honour `BEANIEKIT_SCRATCH` (default `.build`, whose module cache is still stale).

**Finding about Undo and macOS privacy:** the app restored files it had trashed, including after a relaunch. A different program could not: this shell got `Operation not permitted` reading `~/.Trash/<file>` for files the app had trashed, while it could restore files it had trashed itself. Access to Trash items appears tied to the program that put them there. Unverified consequence: a rebuilt development app (new ad hoc signature) may be refused Undo for files an older build trashed. The fallback is dragging the file out of Trash in Finder, or granting Full Disk Access. Check this before relying on Undo across rebuilds.

**Ordinary screen:** `.build/BeanieKit.app` shows the Duplicate cleanup box under Folders to inspect (checked by screenshot, no scan pressed). Its first history call blocked in `getxattr` on a protected folder, which is macOS waiting for the owner to answer its folder-access prompt for this build. Only the owner can answer that prompt. Until then the box shows a spinner.

**Left on disk from this pass:** three 15-byte fixture files in the real Trash named `758271580853491b8b322547582295ef-0/-1/-2` (from a UI run whose test failed after the move; journal in `/private/tmp/guardian-fixture-xBhwAJ`, restorable only by the app or Finder). Other retained fixtures in `/private/tmp`: `guardian-fixture-8RAmf5`, `-MjVsE3` (nothing moved), `-SODBR5` (restored), plus `-EvFAPe` and `-hhopb202` of unknown origin. `beaniekit-batch-ui.*` work folders from today's runs are also there.

Tests after these changes: storage 34/34, `test_guardian*.py` 83/83, focused Swift 58/58, native UI 1/1 in both variants.

## Pass of 22 November, about 20:50 EET

Local Git on `main`, no remote. **Approval state:** the owner approved one policy (recorded in `docs/DECISIONS_AND_OPEN_QUESTIONS.md`, 2026-11-22): an exact duplicate directly in `~/Downloads` with a verified local keeper may go to the macOS Trash without a server archive, after selection and confirmation in the app. Nothing else is approved. **No real personal file has been scanned or moved by this work; the first real run is the owner's own action in the app.**

State of the ordinary duplicate journey:

- **Screen:** Storage Guardian → Storage review now has a "Duplicate cleanup" box (same view as the fixture, `StorageBatchView` in `macOS/BeanieKit/StorageReviewView.swift`): Find duplicates → select (zero by default, sizes shown) → confirm → receipt → Cleanup history → Undo one or all. Built, not yet driven by hand or by XCUITest.
- **Worker:** `guardian/storage_batch_cli.py --home '{"scopes":[...],"compare":[...]}' <verb>`. Scan reuses `storage_review.storage_report` (top-level Downloads duplicates only, keeper must be in a selected folder), a pair that fails a check is left out and counted. Verified here only with `history` (no scan).
- **Engine:** home-scope items are staged in their own folder so they keep their filename in Trash; empty staging folders are removed afterwards. Receipts carry bytes.
- **Helper:** `GuardianTrash` accepts a loose `~/Downloads` file for preflight and an item staged under `~/Library/Application Support/BeanieKit/StorageReview/Recovery/<run>-<n>/`. Verified with a throwaway file created in that recovery folder: refused without a pinned Trash, trashed as `~/.Trash/BeanieKit throwaway proof.dat`, restored, removed. A stray file elsewhere was refused. The fixture round trip was repeated with the new helper. The Downloads preflight success path has not been exercised (it needs a file in the real Downloads).
- **Dev app:** `.build/BeanieKit.app` was assembled by hand from `.build-fresh/debug` (BeanieKit, GuardianTrash, resource bundle), because `scripts/make-dev-app.sh` builds in `.build`, whose module cache is broken. The worker finds the helper in `BeanieKit.app` beside `guardian/` or in `.build/BeanieKit.app`.
- **Tests after these changes:** storage 34/34, `test_guardian*.py` 83/83, focused Swift 58/58 (`.build-fresh/guardian-swift-after.log`).

Next: (1) owner's first real run, small: open `.build/BeanieKit.app`, Storage review, Find duplicates, select 10–20, confirm, check the receipt and Trash, Undo one, then decide about emptying Trash; (2) before or after, an XCUITest/manual pass of the home view against a fixture; (3) fix `.build` or point `make-dev-app.sh`/`build-mac.sh` at a clean scratch path; (4) keeper choice and metadata differences (Finder tags, dates) are still not shown; (5) review exports, installers and folder organisation remain as in the delivery plan.

## Pass of 22 November, about 20:00 EET (earlier today)

Updated 22 November 2026, about 20:00 EET, by Claude. Workspace `~/Code/BeanieKit`, now a local Git repository on `main` (baseline commit 8fefbb4; no remote, nothing pushed). Approval state: the owner approved preparation on fixtures only. **No approval exists for any operation on real personal files.**

Done in this pass, fixtures only:

- The three crash-recovery tests (`test_storage_batch.py` ×2, `test_storage_move.py` ×1) no longer use `os.fork`. In a full-suite run the forked child segfaulted inside `sqlite3.connect` (macOS crash reports `Python-2026-11-22-1929*.ips`, "crashed on child side of fork pre-exec"), so the suite showed 30/33. They now start a fresh interpreter. `python3 -B -m unittest discover -s tests -p 'test_storage*.py'` passes 34/34 three times in a row; `test_guardian*.py` passes 83/83.
- `tests/NativeUI/GuardianBatchScreenTests.swift` prints the fixture path and deletes the fixture only when the test run succeeded. Not compiled or run here (the Xcode runner exit 133 is still open).
- **Real macOS Trash round trip verified on one throwaway file.** Using `.build/BeanieKit.app/Contents/MacOS/GuardianTrash` on fixture `$TMPDIR/guardian-fixture-1gh2jnbk` (left in place, item `at-original`): stage → `trashItem` → verified at `~/.Trash/<run>-0` → Undo back to the fixture. The earlier 513/-5000 denial did not reproduce outside the Codex sandbox. Undo first failed with EPERM opening `~/.Trash`; macOS refuses read access without Full Disk Access but allows a search-only descriptor, so `storage_move.parent()` now opens an approved Trash with `O_SEARCH`. Full Disk Access is not needed. This was a direct worker run, not the app UI.
- `storage_batch.Batch` has a home scope: `Batch(home=..., native_helper=..., keeper_roots=[...])`. Sources are top-level `~/Downloads` files, journal and staging live in `~/Library/Application Support/BeanieKit/StorageReview/Recovery`, each receipt records its keeper folder (new `keeper_root` column, migrated in place), and the native helper is mandatory. Covered by `test_home_scope_keeps_journal_outside_downloads_and_restores_after_reopen` with a fake home and a stub helper.
- Focused Swift suites pass 58/58 from a clean build directory: same command as below with `--scratch-path .build-fresh` and the caches under `.build-fresh`; log `.build-fresh/guardian-swift-baseline.log`. The existing `.build` fails to compile because its module cache holds paths from the old Codex checkout.

Deliberately not done, so nothing can reach real files yet: no CLI or app entry point constructs the home scope, and `macOS/GuardianTrash/main.swift` still accepts only `guardian-fixture-*` paths.

Next, in order: (1) teach `GuardianTrash` the exact home layout (`~/Downloads` preflight, staged files in the Recovery folder above) and test it; (2) feed `storage_review.py` duplicate results into `Batch.prepare` through a home-scope CLI command behind an explicit recorded-approval gate; (3) share the fixture view's select/confirm/receipt/Undo controls with the ordinary Storage review screen; (4) qualify from a fresh build. Open design point: staged files are renamed to `<run>-<position>`, so that is the name the owner would see in Trash. Consider staging inside a per-item folder to keep the original filename before the first real run. Owner decisions still open: whether an exact duplicate with a verified local keeper may go to Trash without a server archive, and the scope of the first real run.

## Earlier resume note (superseded)

Workspace is `~/Code/BeanieKit`. This source copy has no Git metadata. The prior baseline ZIP is `~/Documents/Codex/2026-11-21/new-chat/outputs/BeanieKit-Storage-Guardian-Recovery.zip`. Earlier relative paths below refer to the original chat workspace.

Next edit tests/NativeUI/GuardianBatchScreenTests.swift to preserve failed fixtures and their recovery journals, following the revised delivery plan. Use disposable fixtures only. Run `python3 -B -m unittest discover -s tests -p 'test_storage*.py' > ~/Documents/Codex/2026-11-21/new-chat/work/guardian-retention-storage.log 2>&1`. Expect the existing 33 storage tests to pass. Exercise the controlled simulated failure separately and verify the retained journal after relaunch. If the UI runner aborts, save its log, continue the worker recovery test and record the GUI gate. No production approval. Move verification logs are in `~/Documents/Codex/2026-11-21/new-chat/work/beaniekit-relocation.9zUsAK`.

## Previous implementation checkpoint

This pass implemented grace preview using the existing local archive configuration and persisted restore timestamp, document history with selected Undo, reviewed loose document rename and explicit creation of a missing filing destination with pinned directory identities. Undo preserves the new folder and its additional contents. Installer previews show a filename-derived version where available. Changed guardian/restore_plan.py, guardian/storage_move.py, guardian/storage_review.py, Sources/BeanieKitCore/GuardianRestoreJob.swift, macOS/BeanieKit/StorageReviewView.swift, tests/test_guardian_restore.py, tests/test_storage_move.py, tests/test_storage_review.py, tests/BeanieKitCoreTests/GuardianRestoreTests.swift and docs/STORAGE_REVIEW.md. No interrupted disposable mutation or production approval.

Verified 83 Guardian worker tests, 19 focused Swift tests and 33 storage tests. Latest development ZIP SHA-256 30b015f49adb8f8767a824a0f126642fd9e892496872c1e67005f0a97599b604, /private/tmp/beaniekit-batch-ui.psLGIG/Storage Candidate.zip. Same fresh extraction passed 33 storage and 19 restore worker tests. See ../../work/guardian-grace-worker.log, guardian-grace-swift.log, guardian-document-create-pinned.log, guardian-continued-release.log, guardian-continued-extracted-storage.log and guardian-continued-extracted-restore.log. Previous native UI runner exit 133 remains the current platform evidence. These results do not establish the native UI journey or actual storage reclaim.

Active checkpoint, 22 November 2026 08:46 EET. Next edit the recovery preview in Sources/BeanieKitCore/GuardianRestoreJob.swift and macOS/BeanieKit/StorageReviewView.swift to evaluate the configured grace period from a trusted persisted verification timestamp and report the earliest eligible time. Require a fresh proof and current review classification before any subsequent fixture cleanup. Run `python3 -B -m unittest discover -s tests -p 'test_guardian*.py' > ../../work/guardian-grace-worker.log 2>&1` for worker compatibility and the targeted Swift tests for job timestamps. Expect a fresh restore to be blocked during grace and stale evidence to block after grace. If a trusted time or applicable policy is absent, display a blocked reason. In the isolated test account run `bash scripts/test-guardian-batch-ui.sh --native-fixture` for the actual Trash round trip. Continue independent fixtures if the runner is unavailable.

This pass changed scripts/test-guardian-batch-ui.sh, tests/NativeUI/make_project.py, tests/NativeUI/GuardianBatchScreenTests.swift, guardian/restore_plan.py, tests/test_guardian_restore.py, Sources/BeanieKitCore/GuardianRestoreJob.swift, macOS/BeanieKit/GuardianLabView.swift and macOS/BeanieKit/StorageReviewView.swift. The native XCTest harness uses the actual locations recorded by the batch and checks their removal after Undo. Xcode compiled the updated simulator test and aborted again before assertions, exit 133 in ../../work/guardian-native-ui-retry-final.log. The native fixture mode was not executed in this account. The build wrapper ignored an attempted test filter and unrelated AutoTeam tests aborted in ../../work/guardian-recovery-swift.log. Direct Swift filtering passed 19/19 in ../../work/guardian-recovery-swift-focused.log.

The recovery preview now associates a reviewed item with a saved verified restore and re-reads the current original, copy and restore. Swift binds the receipt to the selected path, checksum and restore ID. 82/82 Guardian worker tests passed in ../../work/guardian-export-recovery-full.log, with 18/18 restore and 3/3 storage protocol tests from the final extraction in ../../work/guardian-recovery-extracted-restore.log and guardian-recovery-preview-final.log. Development candidate SHA-256 01e057f271f1c95303931c957828f11e8e4b89127781d1ac0a42b23ffa0b9edd under /private/tmp/beaniekit-batch-ui.3EtKlq. No interrupted fixture mutations or production approval.

Previous native adapter checkpoint.

This pass edited macOS/GuardianTrash/main.swift, guardian/storage_batch.py, guardian/storage_batch_cli.py, guardian/storage_move.py, guardian/storage_review.py, macOS/BeanieKit/StorageReviewView.swift, scripts/test-guardian-batch-ui.sh, tests/test_storage_batch.py and tests/test_storage_review.py. App candidate SHA-256 a1d2fa892e321d20f3d9619c518d69e20b03ee4dca374ffa4fb2012dcf103a67, temporary ZIP in /private/tmp/beaniekit-batch-ui.vTI6V7. Storage tests 30/30 in ../../work/guardian-category-preview-fixed.log, including a stubbed native rename, occupied original, explicit Undo and unknown response. Extracted worker 3/3 in ../../work/guardian-native-final.log. Actual extracted helper proved read-only discovery and refused a mismatched pin before mutation, ../../work/guardian-native-extracted-helper.log. The first preview regression run caught an editing error in the constants, corrected before the passing run. No interrupted fixture mutations or new production approval.

| Milestone | Implemented | Fixture verified | Extracted UI verified | Production approval |
| --- | --- | --- | --- | --- |
| 1. Native recovery | Standard same-volume user Trash preflight, pinned receipt, exclusive Undo. Ambiguous results remain unresolved. | Native protocol stub and actual read-only/rejection preflight passed. | Pending success-path integration | Pending |
| 2. Ordinary interface | Simulated and native fixture share one view, ordinary cleanup still pending. | Extracted worker passed. | Pending after Xcode exit 133 | Pending |
| 3. Review exports | Reusable classification and read-only original, archive and test-restore verification in the review screen. Grace preview implemented. Approved batch actions pending. | Disposable classification tests and fresh evidence verification passed. | Pending | Pending |
| 4. Installers and accounting | Recovery requirement and filename-derived version preview. Removal and reclaim pending. | Preview test passed. | Pending | Pending |
| 5. Organisation | Document move history, Undo, rename and explicit destination creation. Whole folders, remembered rules and model benchmark pending. | Prior move tests passed. | Pending | Pending |
| 6. Final qualification | Disposable development candidate only. | Extraction and helper refusal passed. | Pending | Pending |

## Earlier checkpoints

Earlier history implementation changed guardian/storage_batch.py, guardian/storage_batch_cli.py, macOS/BeanieKit/StorageReviewView.swift, tests/test_storage_batch_cli.py and tests/NativeUI/GuardianBatchScreenTests.swift. The fixture UI lists prior runs, offers single-file or whole-run Undo and searches paginated scans. Storage suite passed 29/29 in ../../work/guardian-history-final.log. Final worker tests passed 3/3 from the extraction in ../../work/guardian-history-extracted-final.log. The development app and XCUITest compiled. Xcode aborted before running tests with exit 133 in ../../work/guardian-history-extracted-ui.log. The generated fixture ZIP under /private/tmp/beaniekit-batch-ui.5CnYBU had SHA-256 015667b257e0d78895bfa8942b9adc1987f87e3a1e9ba1e206ee65671cb7e7b0. No interrupted mutations from the protocol tests, release candidate or new production approval.

Previous implementation checkpoint, 22 November 2026 08:13 EET. From outputs/BeanieKit, on a macOS executor with a functioning test runner, run `BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX=1 bash scripts/test-guardian-batch-ui.sh > ../../work/guardian-batch-extracted-ui-retry.log 2>&1`. Expect the extracted worker preflight and the simulator UI scan, confirm, relaunch and Undo test to pass. On another test-runner abort, preserve the log and continue the native adapter implementation independently. Next source edit in guardian/storage_batch.py is a native fixture adapter that pins the Foundation Trash directory, identity and bundled helper before dispatch. Use a dedicated Mac test account and disposable fixture for acceptance. Keep unproven acknowledgements unresolved.

This pass added guardian/storage_batch_cli.py, tests/test_storage_batch_cli.py, tests/NativeUI/GuardianBatchScreenTests.swift and scripts/test-guardian-batch-ui.sh, and edited guardian/storage_batch.py, scripts/process_host.py, macOS/BeanieKit/StorageReviewView.swift and tests/NativeUI/make_project.py. The opt-in UI is available only with BEANIEKIT_STORAGE_FIXTURE and uses the simulated adapter. Worker approves opaque IDs from a scan and records the selection before execution. The view starts with zero selected and supports confirmation, cancellation, refreshed history and Undo.

Verified 27/27 storage tests in ../../work/guardian-batch-final.log. Extracted-worker CLI journey passed in ../../work/guardian-batch-extracted-protocol.log. SwiftUI and XCTest compiled. The runner aborted before any UI test with exit 133 (Trace/BPT trap), after earlier OS permission diagnostics. See ../../work/guardian-batch-extracted-ui.log. Disposable ZIP at /private/tmp/beaniekit-batch-ui.WntZEB/Storage Candidate.zip had SHA-256 439591865eb90e031345828c1d47569b65bec683fb501519b84f8d1cec0df307. No release candidate or production approval. Real macOS Trash and the native controls remain unverified. No fixture mutations were left interrupted by the process tests.

Latest pass edited guardian/storage_batch.py, tests/test_storage_batch.py, this handoff and GUARDIAN_DELIVERY_PLAN.md. Explicit reconciliation now verifies a lost reply at the simulated adapter’s known destination and leaves a same-name replacement unresolved. All 26 storage tests passed in ../../work/guardian-trash-reconcile.log. This pass produced no new app candidate. Native UI verification and production approval remain pending. Earlier checkpoints follow.

Working directory `outputs/BeanieKit`. This checkpoint supersedes the prior keeper regression instruction. Edited `guardian/storage_batch.py`, `guardian/storage_move.py`, `tests/test_storage_batch.py`, `Package.swift`, `scripts/make-dev-app.sh`, and this handoff. All mutation tests used temporary guardian-fixture directories. Existing user-facing Recovery ZIP and approval state are preserved.

## Status

- Verified this run: the keeper regression failed against the old implementation, then passed with the guard. 26/26 fixture tests passed, including simulated Trash Undo after restart, occupied originals, cancellation, changed Trash directory, migration and a lost acknowledgement that remains unresolved. Logs are ../../work/guardian-keeper-dispatch.log, guardian-keeper-fixed.log, guardian-trash-undo.log, guardian-trash-guards.log and guardian-trash-migration.log.
- Verified this run: the development wrapper contains the executable native helper. A temporary ZIP extracted under a path containing spaces and the extracted helper rejected an out-of-scope fixture. Logs are ../../work/guardian-helper-bundle.log and guardian-extracted-helper.log.
- Implemented in fixture mode: keeper check at dispatch, typed simulated Trash location and directory identity, exclusive Undo, and reconciliation of interrupted Undo. Current worker accepts only a fixture-local SimulatedTrash directory for these operations.
- Pending: positively identified lost-acknowledgement recovery, approved native Trash directory support, narrow process-host and UI integration, native packaged Trash and Undo, installers, review exports, organisation and final release verification.
- Environment evidence from the earlier run: Foundation denied the native fixture move (NSCocoaErrorDomain 513, underlying -5000). hdiutil image creation returned Device not configured. Production Trash remains gated pending qualification and separate release approval. The fresh extraction here only exercised refusal.

## Evidence

Baseline commands are python3 -B -m unittest discover -s tests -p 'test_storage*.py' and BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX=1 bash scripts/make-dev-app.sh. Logs will be kept under ../../work.

### Baseline checkpoint

The 18 storage tests passed. See ../../work/guardian-final-baseline.log. Source inspection confirmed the active worker only exposes scan, single move and single Undo. The next edit is guardian/storage_batch.py. Implement durable per-item intent and recovery on a fixture volume using known paths before integrating platform Trash.

### Batch engine implemented in fixture scope

Added guardian/storage_batch.py, a fixture-only SQLite batch journal and same-volume staging adapter. No UI or production dispatcher uses it. Before running tests, confirm the fixture uses guardian-fixture-* under a disposable temporary directory. Next add tests for selection, keeper changes, interruption and restore conflicts, then run the focused storage suite. If a crash leaves a staged file, use the fixture journal to reconcile before attempting restore.

### Fixture verification

The development app built successfully. See ../../work/guardian-final-build.log. All 21 focused storage tests passed, including the three new batch tests. See ../../work/guardian-final-fixtures.log. The test harness uses tempfile.TemporaryDirectory with the guardian-fixture- prefix; os.fork exits after the first test rename; the parent reopens the journal and verifies the staged bytes. The fixture is removed by its test cleanup.

Next run the existing Guardian Python tests, then continue with the native Trash adapter and a packaged, isolated UI fixture. The staged state is verified; native Trash, reclaim measurements and UI are pending.

### Multiple comparison folders

Implemented in guardian/storage_review.py and macOS/BeanieKit/StorageReviewView.swift. The old single-root CLI remains accepted. Multiple overlapping scopes are rejected. The native build passed in ../../work/guardian-final-comparison-build.log. Added a targeted scanner test in tests/test_storage_review.py. See ../../work/guardian-final-fixtures.log.

### Packaged fixture checkpoint

Before extraction, use an isolated directory under ../../work. Exclude local configuration, private state and QA media. Run the storage fixture suite from the extracted package; do not launch a cleanup against the real home folder.


### Current checkpoint

22 focused storage tests passed from a freshly extracted development bundle under a path containing spaces. The extracted executable is an arm64 Mach-O. This verified package contents and Python worker tests, not native UI or actual Trash. The verification bundle was temporary and the earlier user-facing package still describes the older recovery milestone.

Focused Swift command used DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer, CLANG_MODULE_CACHE_PATH and SWIFTPM_MODULECACHE_OVERRIDE pointing at .build/ModuleCache and BEANIEKIT_ROOT pointing at the checkout, then swift test --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security --disable-keychain --disable-netrc --filter 'WorkspaceTests|ScriptRunnerTests|Guardian'. See ../../work/guardian-final-swift.log. It ran 58 tests with 36 failures. 35 failing test IDs reproduce ../../work/storage-swift-tests.log. One additional failure is GuardianLabTests.testConcurrentFirstLaunchAcrossStoreActorsCreatesOneRecognizedDatabase. Its cause remains unverified. The archive plan worker returned valid JSON when called directly using the same Python mode and PATH against a disposable fixture.

Changed files are guardian/storage_batch.py, tests/test_storage_batch.py, guardian/storage_review.py, tests/test_storage_review.py, macOS/BeanieKit/StorageReviewView.swift and this handoff. No user files were operated on. No production cleanup permission was recorded.

Archive preflight now reports worker failure, malformed data and scope mismatch separately. Next run the single test using the previous Swift command with --filter GuardianArchivePlanTests.testRealScannerSaveReopenPreservesExactSnapshotAndRoundtableWriter. See ../../work/guardian-archive-diagnostic.log.

Archive root cause reproduced in ../../work/guardian-archive-decode.log. Python emits a Darwin temporary-directory warning on stderr, then valid JSON on stdout. ScriptRunner merges them. Next keep protocol stdout separate for Guardian workers and rerun the focused Swift suites, logging ../../work/guardian-protocol-tests.log. If errors persist, inspect the first failing stage with the synthetic fixture.

Implemented stdout-only capture for Guardian JSON worker callers, while retaining merged output for ordinary script callers. Diagnostic-only fixture logging was removed. Starting focused Swift run; inspect ../../work/guardian-protocol-tests.log.

Next add a scoped native Trash helper and fixture smoke test. Build with xcrun swiftc into .build, then run it only against a fresh disposable fixture. The helper must record the actual URL returned by Foundation. If the host denies access to Trash, capture the OS error and retain the original.

Swift protocol rerun completed with 57 passing and one failing test. Archive, copy and restore suites now pass. The remaining concurrent-initialization failure is consistent with separate fileExists and attributes calls on a transient SQLite journal. Next replace this pair with one no-follow lstat and rerun the concurrency test, logging ../../work/guardian-sqlite-race.log. The first xcrun swiftc launch stalled; use the developer toolchain directly and log the native helper smoke separately.

The SQLite concurrency test passed after replacing the two lookups with one lstat. The native helper compiled but rejected the first fixture before calling Trash. Next compare canonical POSIX paths instead of Foundation's abbreviated /var alias and rerun the disposable native smoke, logging ../../work/guardian-native-trash-smoke.log.

Native Trash on the disposable fixture called Foundation and returned NSCocoaErrorDomain 513 with underlying NSOSStatusErrorDomain -5000. The source remained present. Before attempting an isolated volume, create a small APFS disk image in ../../work and attach only at an empty workspace mountpoint. Record ../../work/guardian-volume-smoke.log. If the host denies attachment, keep the image and continue fixture validation independently.

A disposable APFS image could not be created here. hdiutil returned "Device not configured" before attachment. Exact log is ../../work/guardian-volume-smoke.log. Native Trash and UI verification remain pending. Next harden persisted batch receipt paths and keep interruption reconciliation explicitly read-only. Run python3 -B -m unittest discover -s tests -p 'test_storage*.py' and capture ../../work/guardian-receipt-guards.log. If a receipt points outside the fixture, expect an error before any filesystem mutation.

Added receipt path validation before fixture work and made interrupted item reconciliation explicit. Results in ../../work/guardian-receipt-guards.log. Next rerun all focused Swift suites after the SQLite fix and build a package for exact artifact verification. The old stderr warning remains reproduced only in the previous diagnostic log.

The 23 focused Python tests passed, including a modified receipt that tries to leave the fixture. Next add the read-only volume availability figure beside allocated match sizes and rebuild with BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX=1 bash scripts/make-dev-app.sh. Expect no change to scan eligibility and no reclaimed-space claim. Logs ../../work/guardian-development-build.log and ../../work/guardian-final-python.log.

Next connect the fixture recovery journal to the native helper as a second phase after staging. Persist trashing before launch and the verified macOS path after success. A denied helper call should preserve staged content and an actionable receipt. If the helper disappears after moving the file, leave that item unresolved until its location is proven. Test with a simulated helper first and keep UI integration gated. Log ../../work/guardian-trash-journal.log.

Focused Swift qualification now passed 58/58, and the development app rebuilt successfully. The fixture batch now saves Trash intent before launching the helper. Next exercise denied, acknowledged and missing-acknowledgement outcomes with a synthetic helper. Re-run storage tests and verify them from a fresh extracted development bundle. Record ../../work/guardian-trash-journal.log and ../../work/guardian-extracted-final.log.


### Latest checkpoint

Changed Sources/BeanieKitCore/ScriptRunner.swift and the Guardian JSON callers to keep stderr out of worker JSON. Added separate archive scan error messages. RoundtableStore uses one no-follow lstat per sidecar to eliminate the disappearance race. See ../../work/guardian-focused-final.log. StorageReviewView and guardian/storage_review.py now show available bytes separately from match sizes. Added macOS/GuardianTrash/main.swift as a compiled standalone fixture helper and connected it to the fixture journal only. The helper is not called by the app or shipped as a release. See ../../work/guardian-native-trash-smoke.log, ../../work/guardian-trash-journal.log and ../../work/guardian-extracted-final.log. The temporary extracted artifact verified the executable architecture and worker fixtures, with no native UI Trash result. User files were untouched.
