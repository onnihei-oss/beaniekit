# M5 report: Studio hidden

Branch `m5-hide-studio`, from `bk2/workbench` at `v0.3.1`. Date: 2026-11-28. Part of the owner-approved overnight run.

The owner chose "Hide Studio for now" instead of building Studio generation (decision record, overnight entry). The readiness plan's M5 (OpenRouter image and video, D10) is postponed. No key was made, no call was sent and nothing was spent.

## What changed

| Change | Files |
|---|---|
| The Studio rail item, route and empty screen are removed. The rail shows Dashboard, Work, Roundtable and Guardian, and every screen keeps the dock | `macOS/BeanieKit/BKScreenRegistry.swift`, `BKShell.swift`; Workbench tests check that Studio is gone |
| `BEANIEKIT_KEEP_WORKSPACE=1` keeps a passing UI run's workspace, for screenshots and `.xcresult` evidence, which the M3b cleanup would otherwise remove. The helper now says what it removed | `scripts/cleanup_on_pass.sh` |
| The owner-pause unit test (DEFERRED 19) failed again on a loaded Mac: 150 ms fixture calls let the 10 ms poll miss every call. Its calls now last 1 s | `tests/BeanieKitCoreTests/TableControllerTests.swift` |

A9 (Studio part) is met: the Studio tab is gone from the rail.

## Results

| Check | Result |
|---|---|
| `swift test` | 733 tests, 1 skipped, 0 failures (after the pause-test fix; it failed once before, see above) |
| Pause test alone | 5 of 5 |
| `bash scripts/verify.sh` | pass, 432 Python tests |
| `bash scripts/test-workbench-ui.sh` | 22 of 22 |
| Cleanup helper keep switch | checked by hand: kept with the switch, removed without it |
