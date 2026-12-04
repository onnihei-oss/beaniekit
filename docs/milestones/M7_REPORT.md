# M7 report: Mac notifications, phase 1

Branch `m7-notifications`, from `bk2/workbench` after M5 (`v0.5.0`). Date: 2026-11-29. Part of the owner-approved overnight run.
Plan: `docs/readiness/READINESS_REPORT.md` section 5, row M7. Owner decision for the overnight run: all four kinds, each opt-in, minimal text. Phase 2, the phone transport to the Harri web app, waits for the owner's choice of transport.

## What changed

| Part | What it does | Files |
|---|---|---|
| `ActivityNotifier` | Compares two reads of the activity feed and returns notices only for real transitions: a run that was running and then finished, failed or stopped; a row that newly waits for the owner; a Work check or apply, or a Guardian copy or restore, that finished. The first read after launch or a project switch is only a baseline, so opening the app never fires a stack of old notices | `Sources/BeanieKitCore/ActivityNotifier.swift` |
| Minimal text | Titles and bodies come from fixed words and counts, for example "A Table run finished." or "Cleanup finished: 12 files moved to the Trash. 1 needs review." A prompt, run title, reply, path or file name is never included | same |
| Posting | `UNUserNotificationCenter`, only for kinds the owner switched on, and never in a build without a bundle id (tests, `swift run`) | `macOS/BeanieKit/BKNotices.swift` |
| Settings › Notifications | One switch per kind, all off by default. macOS asks for permission only when the owner turns one on, and the tab says so if notifications are off in System Settings | same, `BeanieKitApp.swift` |
| Hooks | The activity model posts after each re-read of the feed. Storage review posts a cleanup notice with file counts after a home move or undo | `BKActivityModel.swift`, `StorageReviewView.swift` |

## Tests

| Check | Result |
|---|---|
| `swift test --filter ActivityNotifierTests` | 4 tests: baseline never notifies; only real transitions of enabled kinds; no title, prompt or path in any notice, and at most 80 characters; kinds off until switched on |
| `swift test` | 737 tests, 1 skipped, 0 failures |
| `bash scripts/verify.sh` | pass |
| `bash scripts/test-workbench-ui.sh` | 22 of 22. Settings › Notifications shows four switches, all off (checked in `openGallery`) |
| `bash scripts/test-native-ui.sh` | 19 of 19 (1 skipped). The classic screens are unchanged by the activity hooks |

Not tested here, by design: a real banner on screen. It needs the owner to click Allow once, so it's a manual check. The readiness plan's "manual check on your phone" belongs to phase 2.

## Next owner decisions

- Try it: turn on a kind in Settings › Notifications, allow it when macOS asks, then finish a run.
- Phase 2: choose the phone transport (the Harri backend, ntfy or Pushover).
