# M8 report: CLI and engine launch hardening

Branch `m8-cli-hardening`, from `bk2/workbench` after M5 (`v0.5.0`). Date: 2026-11-29. Part of the owner-approved overnight run.
Plan: `docs/readiness/READINESS_REPORT.md` section 5, row M8, and the Claude and Codex rows of the integration table (tested-version range, drift notice, canary on the real call).

## What changed

| Change | Files |
|---|---|
| One interpreter by absolute path, `/usr/bin/python3`, for all 14 engine launches instead of `/usr/bin/env python3`. Scripts that import nothing from their folder run with `-I -B`. Scripts that import siblings run with `-E -s -B`, which ignores `PYTHON*` variables and user site-packages but keeps the script folder. `process_host.py` re-execs its child with `-E -s -B` | `Sources/BeanieKitCore/PythonRuntime.swift` and the 14 launch sites, `scripts/process_host.py` |
| Every Git run in an owner's repository passes `core.fsmonitor=false` and `core.hooksPath=/dev/null`, and uses `/usr/bin/git` when present, so a repository's own config can't run code during a scan | `guardian/storage_review.py`, `storage_folders.py`, `temp_cleanup.py` |
| OpenRouter requests send `allow_fallbacks: false`, matching the app's "no fallback" promise | `roundtable/api_turn.py` |
| The Codex sign-in check reads the status line defensively. An API-key login is refused by name, "not logged in" says to run `codex login`, and unknown text is reported as a possible CLI change | `roundtable/live_service.py` |
| Tested CLI versions: claude 2.1.330 and codex 0.171.0. The Claude probe and a `codex --version` read feed a notice in the seat picker when the installed version is newer or older | `CLIVersions.swift`, `ClaudeDiscovery.swift`, `claude_probe.py`, `TableController.swift`, `TableChairs.swift` |
| Resuming an interrupted run rechecks every seat, and the Claude sign-in, before any call. A seat that is gone stops the resume with a reason, and nothing is sent | `TableController.swift` |
| `scripts/claude_canary.py`: one approved live call through the app's exact Claude command (D16). It refuses to run without `--approved-one-call`, and its summary redacts the home path and emails | `scripts/claude_canary.py` |

## The canary (D16, the one approved call)

The CLI is signed in (plan max, CLI 2.1.330), but the real `--print` call exited 1. The app stopped without a retry. Flags and the sandbox were ruled out locally with an empty prompt, which makes no model call and gets the CLI's own "Input must be provided" error. **Cause open.** The likeliest explanation is that the app's sandboxed environment blocks writes the CLI needs under `~/.claude`. Until this is settled, treat the app's live Claude seat as not working. The canary now records the CLI's own error text (redacted), so the next approved run will show the cause.

The CLI also warned that this sign-in can end at any time up to 2026-12-01.

## Side effect to know about

`roundtable/live_service.py` is one of the sources the Appearance worker stages and hashes. Changing it marks saved Appearance candidates as made from an older source. That is the intended staleness check, not a fault.

## Results

| Check | Command | Result |
|---|---|---|
| Swift unit tests | `swift test` | 739 tests, 1 skipped, 0 failures (after fixing one test that still expected `python3` as the first argument) |
| Repo checks | `bash scripts/verify.sh` | pass |
| Native UI | `bash scripts/test-native-ui.sh` | 19 of 19 (1 skipped) |
| Workbench UI | `bash scripts/test-workbench-ui.sh` | 22 of 22 |
| Guardian lab, restore, copy, failure, archive plans, batch | `scripts/test-guardian-*-ui.sh`, `test-archive-plans-ui.sh` | 16 of 16 |
| UI worker | `bash scripts/test-ui-worker-ui.sh` | 1 of 1 |
| Butler motion, source preview, Work preview, workspace switch guards | their scripts | pass |
| Auto-team UI | `bash scripts/test-auto-team-ui.sh` | 1 of 2 in the chain; 2 of 2 on rerun. A layout flake in the team sheet |
| Creative UI | `bash scripts/test-creative-ui.sh` | 61 of 63 (6 skipped) in the chain. test39 failed in the chain and passed on rerun (layout flake). test13 fails, and fails the same way on `v0.5.0` |
| Local history UI | `bash scripts/test-local-history-ui.sh` | 0 of 1. Fails the same way on `v0.5.0` and on `v0.1.0`, which passed it in M1 |

### The two failures that were already there

Both reproduce on the base before M8, so M8 did not cause them. The test window now opens at 980×740, on a display 1117 points tall. In that window the Butler portrait in the dock sits on top of the "Local AI readiness…" button, so the test's click lands on the portrait and the sheet never opens. Creative test13 hits the same short-window geometry (readiness plan R6: "Creative geometry is environmental"). In M1 the same v0.1.0 code passed, so the display setup has changed since then.

The portrait covering a button in a short window is also a small real UI problem, not only a test problem. Recorded for a later slice: either keep the dock clear of the content's last row, or have the tests scroll the button clear first.

## Merge

**Not merged.** Strictly, the whole gate isn't green, so the overnight "merge only when green" rule holds it, and the auto-mode check blocked the merge for that reason. Every M8-sensitive suite passes, and the two red suites are red on `v0.5.0` too. The branch already has `bk2/workbench` (M7) merged in, so the owner's merge is conflict-free:

```bash
git checkout bk2/workbench && git merge --no-ff m8-cli-hardening && git tag -a v0.8.0 -m "M8: CLI and engine launch hardening"
```

## Next owner decisions

1. Approve a second canary call (D16) once you can look at the CLI's error text with me, or try a live Claude seat yourself.
2. Renew the Claude CLI sign-in before 2026-12-01.
3. The short-window overlap: fix the layout, or only the tests.
