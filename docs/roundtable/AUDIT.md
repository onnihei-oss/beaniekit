# Roundtable v2 — M0 baseline (22 Nov 2026)

Branch `roundtable-v2` at 869e885 (= `main` 05591d4 + spec/setup files only; no source change).
Toolchain: Xcode's (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, pinned by the scripts).
Claude Code 2.1.330 (`--json-schema`, `--effort` present). Codex CLI 0.171.0-alpha.13 (`--output-schema` present).
Every later gate compares against this table. "No previously passing test may fail."

| Suite | Command | Exit | Ran | Pass | Fail |
|---|---|---|---|---|---|
| Python + Swift parse | `bash scripts/verify.sh` | 1 | 299 | 298 | 1 error |
| Swift package tests | `bash scripts/build-mac.sh test` | 0 | 372 | 372 | 0 |
| Native UI (XCUITest) | `bash scripts/test-native-ui.sh` | 65 (TEST FAILED) | 14 | 9 | 5 |

## Known baseline failures (not regressions)

- **Python** `test_native_ui_harness.NativeUIHarnessTests.test_restore_fixture_is_separate_with_no_live_routes_or_production_delay`:
  `tests/NativeUI/make_project.py --guardian-restore-fixture` raises
  `ValueError('Cannot safely stage restore delay')` in `guardian_restore_fixtures.py:12` (a source
  needle no longer occurs exactly once). Guardian fixture; out of scope (Storage Guardian is not touched).
- **Native UI** failing: `test00QuestionAndNotesAcceptKeyboardFocus`, `test09LocalReadiness…`,
  `test10ProjectBriefSaves…`, `test11ProjectBriefApproval…`, `test12SavedLocalHistory…`.
  test09–12 look for local-model/history controls that no longer exist in Sources (as the owner noted).
  test00 fails at its first `waitForExistence` (generated NativeScreenTests.swift:37, "Open saved…" button)
  on the suite's first app launch; likely startup timing. **Differs from the owner's note**
  (owner listed test08–12; observed test08 passes and test00 fails). Both sets have 5 failures.
- Passing native UI tests (must stay passing): test01–test08, test13.

## Saved sessions finding

`find ~/Documents ~/Code -path "*local-data/roundtable/sessions.sqlite"` → one database:
`~/Code/BeanieKit/local-data/roundtable/sessions.sqlite` (git-ignored), `user_version` 7, **0 sessions**.
Opened read-only (`sqlite3 -readonly`). No data moved or merged.

Raw logs (scratch, not committed): verify.log, swift-test.log, native-ui.log.
