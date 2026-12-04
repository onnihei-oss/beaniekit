# Baseline before the Workbench build (stage S0, 2026-11-24)

Source: `bk2/workbench`, identical in code to `roundtable-v2` 02de870 (the branch adds only `docs/bk2/`, `.claude/settings.json` and `.claude/skills/swiftui-pro/`). Anything listed here as failing failed **before** the build and is not a blocker in later gates. A later gate counts as a regression only if a script or test that passes here fails.

## Test suites (run in kickoff K2, 2026-11-23 21:35 to 23:55, on bc31489)
| Suite | Command | Baseline |
|---|---|---|
| Swift | `bash scripts/build-mac.sh test` | 683 tests, 1 skipped, 0 failures |
| Python | `python3 -B -m unittest discover -s tests` | 352 tests, 1 error (`test_native_ui_harness…test_restore_fixture_is_separate_with_no_live_routes_or_production_delay`, known since the fix pass) |
| Native UI | `bash scripts/test-native-ui.sh` | 19 tests, 18 pass, test11 skipped by design |
| auto-team UI | `bash scripts/test-auto-team-ui.sh` | 2 of 2 pass |
| butler-motion | `bash scripts/test-butler-motion.sh` | pass |
| guardian-batch UI | `bash scripts/test-guardian-batch-ui.sh` | pass |
| source-preview guards | `bash scripts/test-source-preview-guards.sh` | pass |
| work-preview guards | `bash scripts/test-work-preview-guards.sh` | pass |
| workspace-switch guards | `bash scripts/test-workspace-switch-guards.sh` | pass |
| archive-plans UI | `bash scripts/test-archive-plans-ui.sh` | **failed before the build**: 3 of 3 (radio button "Selected-folder scan · read only" not found) |
| creative UI | `bash scripts/test-creative-ui.sh` | **failed before the build**: 16 of 63 (test04, 13, 22, 24, 32, 39, 41, 42, 43, 47, 48, 57, 62 and three missing-fixture errors) |
| guardian-copy UI | `bash scripts/test-guardian-copy-ui.sh` | **failed before the build**: 3 of 3 (same radio button) |
| guardian-failure UI | `bash scripts/test-guardian-failure-ui.sh` | **failed before the build**: 3 of 3 |
| guardian-lab UI | `bash scripts/test-guardian-lab-ui.sh` | **failed before the build**: 3 of 3 |
| guardian-restore UI | `bash scripts/test-guardian-restore-ui.sh` | **cannot stage before the build** ("Cannot safely stage restore delay") |
| local-history UI | `bash scripts/test-local-history-ui.sh` | **cannot stage before the build** ("Unique working-build resource accessor required") |
| ui-worker UI | `bash scripts/test-ui-worker-ui.sh` | **failed before the build**: test01 (3 vs 2) |
| ui-worker preview | `bash scripts/test-ui-worker-preview.sh` | not runnable offline (needs a candidate folder from an approved live run) |

Per the speed plan, the extra UI scripts are rerun only in S7; the three main suites and the new-shell UI tests run at every gate, the classic native suite after S3, S6 and S7.

## Screenshots (S0, 2026-11-24 00:50 to 01:02)
Six native tests run against the fixture workspace ("Earlier workspace", fixture mode, providers `/usr/bin/false`):
`bash scripts/test-native-ui.sh -only-testing:NativeScreenTests/NativeScreenTests/{test03…,test07…,test14…,test15…,test16…,test18…}` → 6 tests, 0 failures, 705 s. Attachments exported with `xcrun xcresulttool export attachments`; 11 kept in `qa/bk2/baseline/` (two duplicate approval-sheet images dropped), 1960 × 1504 px (980 × 752 pt at 2x). They show the classic shell: sidebar, Classic Roundtable, Table screen, approval sheet, pause sheet, history and seat picker.

## Backup (S0, 2026-11-24 00:40)
`~/BeanieKit-backups/2026-11-24/`, copy only (`cp -Rpn`), nothing moved or deleted:
- `repo-local-data/` = repo `local-data/` (420 files; `roundtable/sessions.sqlite` is the only project database, because the workspace root is the repo itself: no `local-config/ui-settings.json`).
- `application-support/` = `~/Library/Application Support/BeanieKit/` (4 files: `roundtable-registry.sqlite` model registry, `StorageReview/Recovery/native.sqlite`, two lock files).
- `SHA256SUMS` lists all 424 files; source and copy checksums matched file for file, and `shasum -a 256 -c SHA256SUMS` passes. `pragma integrity_check` is `ok` on all three databases (read-only, immutable open of the copies).
- The owner's own BeanieKit app was open (pid 62818 since 2026-11-23 09:50); no `-wal`/`-journal` files existed and the last writes were at 2026-11-23 09:55, so the copy is consistent. The app was not quit.
- `README.txt` in the folder says how to check and restore.
