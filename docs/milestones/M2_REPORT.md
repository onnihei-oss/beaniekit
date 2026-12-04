# M2 report: a real app on this Mac

Branch `m2-real-app`, cut from `bk2/workbench` after the M0 and M1 merges (`v0.1.0`). Date: 2026-11-28.
Plan: `docs/readiness/READINESS_REPORT.md` section 5, row M2 (gaps G-M4, G-M5, G-M6; E1, E2, E7, E8, E11, E12, E13). Owner decisions: `docs/DECISIONS_AND_OPEN_QUESTIONS.md`, entry of 2026-11-28.

## What changed

| Area | Change | Files |
|---|---|---|
| Finding the checkout (G-M5, E7) | `Workspace.locate` tries `BEANIEKIT_ROOT`, then the walk up from the launch folder and the executable (dev runs and UI fixtures, unchanged), then the checkout recorded in the app's Info.plist (`BKWorkspaceRoot`) at build time. A copy outside the checkout finds its engines and `local-data/` | `Sources/BeanieKitCore/Workspace.swift`, `macOS/BeanieKit/BeanieKitApp.swift`, `tests/BeanieKitCoreTests/WorkspaceTests.swift` (3 new tests) |
| Release build and signing (G-M4, E1, E2) | `make-dev-app.sh [debug\|release]`. It finds "BeanieKit Dev" without `-v`, because the self-signed certificate is listed as not trusted but signs fine. Helper identifiers use the final prefix | `scripts/make-dev-app.sh` |
| Bundle id (E12) | `io.github.onnihei-oss.beaniekit`, version 0.2.0 (build 2) | `macOS/BeanieKit-DevInfo.plist` |
| Old settings | Copied once from `local.beaniekit.sprint0`: the shell choice, screen effects, the last signed-in Claude path and quota windows. The old domain is only read. Only the app with the final bundle id copies, so test builds never pick up the owner's settings | `Sources/BeanieKitCore/LegacyPreferences.swift`, `tests/BeanieKitCoreTests/LegacyPreferencesTests.swift` (2 tests) |
| Backup before migration (G-M6, E8) | Before a session database moves from schema 1–6 to 7, a `VACUUM INTO` copy goes to `backups/sessions-v<N>-<UTC time>.sqlite` beside it (mode 0600). If the copy fails, the migration stops and the data is kept. BeanieKit never removes these copies | `Sources/BeanieKitCore/SQLiteBackup.swift`, `RoundtableStore.swift`, `tests/BeanieKitCoreTests/LiveRoundtableTests.swift` (1 test) |
| Logging (E11) | `os.Logger` under the bundle id, categories app, workspace, storage and process. Values are private unless marked public. Only fixed words, counts, statuses, versions and engine file names are public | `Sources/BeanieKitCore/BKLog.swift`, `ScriptRunner.swift` |
| Icon (E13) | A flat beanie on the dark theme colours, drawn by a script with no image files | `scripts/make-app-icon.swift`, `macOS/AppIcon.icns` |
| Docs | Release build, signing and log steps | `README.md`, `START_HERE.md`, `CHANGELOG.md`, `docs/bk2/DEFERRED.md` row 1 |

## Changed from the readiness plan

- **The data stays in the checkout's `local-data/`.** The plan moved it to Application Support with a copy-only migration (A7). The owner chose the checkout because it is inside the server backup (D17). So there is no data migration, and nothing is copied or moved. A7 now means: a pre-migration copy exists, and the data stays where the backup reaches it.
- **The engines are not bundled.** The app uses the recorded checkout instead. That is the plan's second option ("keep a pinned engine path"), stored in the app bundle rather than in Application Support. Nothing is written to `~/Library` for it.

## Acceptance

| Id | Criterion | Result |
|---|---|---|
| A5 | Signed release build | `bash scripts/make-dev-app.sh release` exit 0. `codesign -dvv` shows `Identifier=io.github.onnihei-oss.beaniekit` and `Authority=BeanieKit Dev`. `codesign --verify --strict --deep` passes. arm64, 29.8 MB (the debug build is 46 MB) |
| A6 | Works outside the checkout | A copy in a scratch folder outside the checkout, opened with `open -n` (cwd `/`), logged "BeanieKit folder found by buildRecord" and no settings error. Unit test with cwd `/` and the executable under `/Applications`: pass. **Not done:** a UI test that clicks through from outside; the check is the log plus the unit tests |
| A7 (revised) | Backup before migration, data in a backed-up place | Unit test: a v1 database gets one `sessions-v1-…sqlite` copy (mode 0600, user_version 1, the same row), the store moves to v7, and a second open adds no copy |
| A13 | Failures leave a trace | `/usr/bin/log show --last 1m --info --predicate 'subsystem == "io.github.onnihei-oss.beaniekit"'` shows the app's launch entries and "team_runner.py succeeded in 0.2 s" after the bridge test. Failures are logged at error level, which is kept on disk |

## Results

| Check | Command | Result |
|---|---|---|
| New unit tests | `swift test --filter 'WorkspaceTests\|LegacyPreferencesTests\|LiveRoundtableTests'` | 21 tests, 0 failures (6 new) |
| Swift tests | `swift test` | 733 tests, 1 skipped, 0 failures (727 before M2, plus 6 new) |
| Repo gate | `bash scripts/verify.sh` | pass: preflight, manifest, 361 Python tests, 28 scripts `bash -n`, Swift parse |
| Workbench UI | `bash scripts/test-workbench-ui.sh` | 22 of 22 |
| Release app | `bash scripts/make-dev-app.sh release` | exit 0, 125 s build |

## Remaining risks

- **Keychain asks once.** The signature changed from ad-hoc to "BeanieKit Dev", so the first Keychain read for each stored key asks for permission once. Choose "Always Allow". It should not ask again after a rebuild.
- **The app depends on the checkout staying put.** If `~/Code/BeanieKit` moves, rebuild, or pick the folder in Settings. At publish, the new checkout's app is pointed at the old checkout's data, or the owner copies `local-data/` over.
- **`git clean -x` or deleting the checkout removes the data.** The server backup is the safety net (owner decision).
- **The model registry and usage ledger** stay in `~/Library/Application Support/BeanieKit/roundtable-registry.sqlite`, which may be outside the server backup. It holds model prices and token use, not sessions.
- **Still claims macOS 14+** (`LSMinimumSystemVersion`), but it is built for arm64 only and tried on macOS 26 only (E21).
- **The old settings domain** `local.beaniekit.sprint0` is left in place. Removing it is the owner's call.

## Lessons

- Compare the readiness plan with the newest owner decision before coding. The plan's data move (A7) no longer fitted, and dropping it removed the riskiest part of M2.
- In zsh, `log` is a shell builtin. Use `/usr/bin/log show`.
- A cheaper subagent in its own worktree drew the icon in about a minute while the main work went on. Its script and the rendered sizes were checked before the commit was taken.

## Next owner decision

Merge `m2-real-app` into `bk2/workbench` and tag `v0.2.0`. To use the app: copy `.build/BeanieKit.app` to `~/Applications` (an owner action; Claude didn't install it). M3 (Guardian) needs your sign-off on the exact new wording of AGENTS rule 4 (D11). It will be proposed at the start of M3.
