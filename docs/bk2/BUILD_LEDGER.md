# BeanieKit 2.0 Workbench build ledger

Branch `bk2/workbench` from `roundtable-v2` 02de870. One row block per stage. A new session reads this file, `LESSONS.md` and `DEFERRED.md`, then continues from the first stage that is not "done".

| Stage | Section | Status | Commit | Undo |
|---|---|---|---|---|
| K kickoff | 1 | done (owner present, 2026-11-23 21:30 to 2026-11-24 00:40) | bc31489, 16b3696, 632a2aa, fc8823d, 6bb8d6f | `git revert` of those commits, newest first |
| S0 baseline and backup | 1 | done 2026-11-24 01:05 | c387886 | `git revert c387886` (backup folder outside the repo stays; it is copy-only) |
| S1 truth map and decisions | 1 | done 2026-11-24 01:10 | 2234b01 | `git revert 2234b01` |
| S2 tokens, fonts, components | 2 | done 2026-11-24 01:35 | 92e6460 | `git revert 92e6460` |
| S3 shell | 2 | done 2026-11-24 03:10 | e09fd90 | `git revert e09fd90` (returns to the classic default and removes the shell; S2 parts stay) |
| S4 feed, Harri, Dashboard | 3 | done 2026-11-24 (lane, merged by the owner) | 9e05a71 merge, 4a7deed, 1562b3a | `git revert -m 1 9e05a71` after reverting 1562b3a and 4a7deed |
| S5 Roundtable | 4 | done 2026-11-24 (lane, merged by the owner) | 8c7d294 merge, 4a7deed, 1562b3a | `git revert -m 1 8c7d294` after reverting 1562b3a and 4a7deed |
| S6 Work | 5 | skipped by the owner (`S6: skip`), 2026-11-24 12:50 | 9d02d64 (records only) | `git revert 9d02d64` |
| S7 final check | 6 | done 2026-11-24 22:20 | ae85050 … 251d5d7 and the report commit (13 commits; list in the section 6 block) | `git revert` of those commits, newest first (tests, docs, screenshots and the ebececa / 29f7698 fixes) |

## K kickoff
See `KICKOFF_REPORT.md`. K1 skipped (ad-hoc signing), K2 baseline run, K3 SwiftUI Pro only, K4 partial (Codex weekly limit), K5 key stored and credit confirmed.

## S0 baseline and backup
**Plan.**
- Files: no source change. New `docs/bk2/BUILD_LEDGER.md`, `docs/bk2/BASELINE.md`, baseline screenshots in `qa/bk2/baseline/`.
- Backup: repo `local-data/` and `~/Library/Application Support/BeanieKit/` (model registry `roundtable-registry.sqlite`, Guardian recovery `native.sqlite`) to `~/BeanieKit-backups/2026-11-24/`, `cp -Rpn`, SHA-256 of every file. The workspace root is the repo itself (no `local-config/ui-settings.json`), so `local-data/roundtable/sessions.sqlite` is the only project database.
- Test baseline: the K2 run on bc31489 counts as the baseline. Source has not changed since (only `docs/bk2/` and `.claude/skills/`).
- Screenshots: six native tests (test03, 07, 14, 15, 16, 18) through the existing `shot()` helper, exported with `xcrun xcresulttool`; at most 12 kept.
- Tests to add: none (no code).

**Result.**
- Backup: `~/BeanieKit-backups/2026-11-24/`, 424 files, SHA-256 of source and copy match, `shasum -c` passes, `pragma integrity_check` ok on all three databases. Details in `BASELINE.md`.
- Baseline: K2 results recorded in `BASELINE.md`; 7 of the extra UI scripts fail or cannot stage before the build.
- Screenshots: `qa/bk2/baseline/` 01 to 13 (11 files; 09 and 11 dropped as duplicates), from `test-native-ui.sh -only-testing` test03, 07, 14, 15, 16, 18: 6 tests, 0 failures.
- Gate (run on the S1 tree, docs-only change): `bash scripts/build-mac.sh test` 683 tests, 1 skipped, 0 failures; `python3 -B -m unittest discover -s tests` 352 tests, 1 error (baseline). New-shell UI tests: none exist yet. Screenshot review: not applicable (no new UI; the images are the classic-shell reference).
- Deferred: none new.

## S1 truth map and decisions
**Plan.** Documents only: verify every row of `16_TRUTH_MAP.md` against the code, write the result to `TRUTH_MAP.md`, add one entry to `docs/DECISIONS_AND_OPEN_QUESTIONS.md`. No tests to add.

**Result.**
- `docs/bk2/TRUTH_MAP.md`: every row checked with file:line evidence (read-only subagent pass, then spot checks of the corrections). Changed from the supplied map: breadcrumb is new derived text; global Stop is enabled only for Classic live runs and the Work workers (tables keep their own Cancel); Ollama state needs a loopback call; Claude/Codex "found" are file checks, OpenRouter "key stored" must use `OpenRouterKeyStore.presence()`; no stored Codex percentage or OpenRouter month spend; `ActivityFeed` does not exist yet; `TableRun` has no timestamps (hour chart uses session `updatedAt` or leaves tables out); the engine has nine stages but today's strip shows five; claim marks are verifiedSource, notVerified, agreedUnverified, reasoned; no live "spent so far" during a run; "approval expired" is an error message, not a standing state; "Add a note for both" absent; Guardian copy/restore job records are real.
- `16_TRUTH_MAP.md` keeps the supplied text with one line pointing to the verified file.
- Decisions entry "Owner decision: BeanieKit 2.0 Workbench shell and design for the bk2 build" appended (shell and rail, dark only, principle 6 bounded by the truth map, PLAN_V3 "not touched" list superseded for Butler views and the navigator, Studio empty, Harri in view text only, amendments 1 to 5 not applied, kickoff results, what is still not approved).
- `LESSONS.md`: four lessons added.
- Gate: same run as S0 (both stages are documents only).

## S2 tokens, fonts, components (section 2, started 2026-11-24 01:15)
**Plan.**
- Add: `design/tokens.json` (single source), `scripts/gen_bk_theme.py` → `macOS/BeanieKit/BKTheme.swift`; fonts in `macOS/BeanieKit/Resources/` (five Atkinson TTFs, Beanie Pixel Ext, two OFL texts) registered once per process with `CTFontManagerRegisterFontsForURL(.process)` through `WorkshopAssets.bundle`; `BKFonts.swift` (type roles; pixel font with Ext as CoreText cascade), `BKControls.swift` (keys, focus ring, segmented switch, picker key), `BKLED.swift`, `BKPanels.swift` (notched panel, inset, panel, dot grid, scanlines, state panel, loading line), `BKStageBar.swift` (stage bar, segment counter), `BKStatusLine.swift`, `BKGallery.swift` (gallery, Settings › Developer, shell choice); `Sources/BeanieKitCore/WorkbenchDesign.swift` (signals, shell choice, size classes, screen effects, stepped timing, contrast).
- Change: `BeanieKitApp.swift` Settings scene becomes Engine and Developer tabs; a "Component gallery" window scene. Old screens untouched.
- Tests: `tests/BeanieKitCoreTests/WorkbenchDesignTests.swift`, `tests/test_bk_theme.py`, new UI runner `scripts/test-workbench-ui.sh` with `tests/NativeUI/WorkbenchScreenTests.swift` (test01 gallery, fonts, LED words, disabled key).
- Screenshots: gallery top, middle and end from test01 (XCUITest window screenshots, fixture workspace).
- Decision taken without the owner (rule 12): a launch with `BEANIEKIT_ROOT` stays classic unless `BEANIEKIT_SHELL` says otherwise, because the existing suites cannot be edited and pin the root. Logged in DEFERRED.

**Result.**
- Gate (on the S2 tree before the review fixes; the fixes touched only app view files): `bash scripts/build-mac.sh test` 691 tests, 1 skipped, 0 failures (8 new); `python3 -B -m unittest discover -s tests` 358 tests, 1 error (baseline; 6 new pass); `bash scripts/test-workbench-ui.sh` test01 passed. After the review fixes: build clean, `tests.test_bk_theme` 6 OK, `test-workbench-ui.sh` test01 passed again (final run 01:33).
- Screenshot review: fresh subagent, fixed checklist, two rounds. Round 1 found 11 problems (gold on an expired request, bleed under the title bar, unpinned hover/pressed/focus, phosphor outside the terminal, two timers, solid needs-you segment, `▶` prefix, LED on empty state, pixel Ext spacing, three missing section 7 states, wrapping LED labels). Round 2: nine fixed, one partly (label cell widened after), one new minor (LED as bullet, removed). Remaining: pixel Ext spacing, DEFERRED row 6.
- Screenshots: `qa/bk2/s2/1-gallery-top-fonts-keys-leds.png`, `2-gallery-middle-…`, `3-gallery-end-…`.
- Deferred: rows 5 (shell choice with `BEANIEKIT_ROOT`) and 6 (pixel Ext spacing).
- Classic shell and old screens unchanged; Settings gained a Developer tab (Engine tab first, so `workspace.folder` is where it was).

## S3 shell (section 2, started 2026-11-24 01:40)
**Plan.**
- Add: `BKShell.swift` (Workbench shell: window chrome with an empty unified `NSToolbar`, 52 pt title bar with project picker, breadcrumb, pinstripe drag area, "Find screen ⌘K", the existing global stops; 176 pt rail; status line from on-disk CLI checks and the stored limit record; size class from one root `GeometryReader`), `BKScreenRegistry.swift` (routes, `BKScreenContext`, the registry hosting the existing screens unchanged, Studio empty state).
- Change `BeanieKitApp.swift` once: `RootWorkspaceView.workspaceContent` chooses the classic `NavigationSplitView` (unchanged) or the Workbench shell by `BKShellChoice`; the classic toolbar is applied only in the classic shell. Every guard stays in the root (`navigationAvailable`, sheets, `.id(projectScopeKey)`, feeds, `WorkshopStopCommands`, Quit). The fixture-patched `RoundtableLibrary(` line is untouched.
- Tests: Workbench UI tests for the shell (rail routes, Studio empty state, ⌘1/2/3 and ⌘K, project picker click in the title bar, traffic lights centred at 52 pt, Stop and Quit same as classic, 980 × 700 layout); classic native suite at the gate.
- Screenshots: Dashboard, Work, Roundtable, Table, Studio, Guardian in the Workbench at 1280 × 800 and the narrow 980 × 700 case.
- Default flips to the Workbench only if the gate passes.

**Result.**
- Built: `BKShell.swift`, `BKScreenRegistry.swift`; `BeanieKitApp.swift` changed once (`workspaceContent` picks the shell, `bkClassicToolbar` applies the classic toolbar only in the classic shell); `BKShellChoice.buildDefault` is now `.workbench` (flipped before the gate so the classic suites ran against it).
- Design change found by testing: controls drawn under the empty toolbar never got clicks, so the bar's controls are one toolbar item hosting SwiftUI (`BKWindowChrome`). Traffic lights measured centred at 26 pt in the 52 pt bar.
- Gate on the final tree (03:05): `bash scripts/build-mac.sh test` 691 tests, 1 skipped, 0 failures; `python3 -B -m unittest discover -s tests` 358, 1 error (baseline); `bash scripts/test-workbench-ui.sh` 8 of 8 passed (gallery; rail and Studio; ⌘1/2/3 and ⌘K; title bar clicks, centred lights, 1280 × 800 and minimum size; Stop and Quit in the Workbench (menu and bar key) and in the classic shell; minimum size per shell). Classic native suite `bash scripts/test-native-ui.sh` (01:53 to 02:28, with the Workbench default already flipped, before the review fixes, which touched only Workbench-only code): 19 tests, 1 skipped (test11 by design), 0 failures, same as the baseline. Fixture patch needles: all 7 still occur exactly once.
- Screenshot review: fresh subagent, two rounds. Round 1: bleed of scrolled content through the bar (critical), sizes unverified, Butler dock on Studio, bar overflow risk, native rounded menu, oversized Stop key, ok LED during runs, missing chevron, rail vs breadcrumb names, Ollama missing, unattached "no live gauge". Fixed: bleed (clip plus macOS 26 scroll edge effect hidden), exact 1280 × 800 and minimum sizes, Studio without dock, bounded picker and truncating breadcrumb, small Stop key, rail names, "no live gauge" removed. Round 2: all fixed except the deferred ones; one new minor (picker stretched to 240) fixed after.
- Screenshots: `qa/bk2/s3/01` to `11` (1280 × 800 except 09 and 10 at the minimum); `qa/bk2/s2/` refreshed from the same run.
- Deferred: rows 7 to 11 (native menu, ok LED during runs, Ollama item, picker chevron, minimum height 740 classic / 752 Workbench against the spec's 700).
- Not covered: the 12 extra UI scripts were not rerun (speed plan: S7); a worst-case long project name at 980 wide has no screenshot.

## Sections 3 and 4 together (two lanes, started 2026-11-24 03:25)
Owner start line: "sections 3 and 4 together". Per the speed plan, S4 and S5 run as two lanes in separate git worktrees from 62e58dd:
- Lane S4 (section 3): `.claude/worktrees/bk2-s4`, branch `bk2/s4-feed-harri-dashboard`.
- Lane S5 (section 4): `.claude/worktrees/bk2-s5`, branch `bk2/s5-roundtable`.
- Shared change first: `scripts/test-workbench-ui.sh` joins every `tests/NativeUI/Workbench*Tests.swift` and waits for the one UI lock (62e58dd), so each lane adds its own test file and UI suites never run at the same time.
- Each lane writes `docs/bk2/lanes/S<n>_NOTES.md` instead of this ledger. The lead merges the lanes into `bk2/workbench` one at a time with the full gate and an independent screenshot review after each merge, then writes this ledger and the two section reports.

**Lane results (each lane's notes: `docs/bk2/lanes/S4_NOTES.md`, `S5_NOTES.md`).**
- Lane S4 (`bk2/s4-feed-harri-dashboard`, 104eb4c … c016162): the Butler dock moved out of `GuardianLabView.swift` byte for byte (`BKButlerDock.swift`); `ActivityFeed` in Core (read-only over the existing stores, 10 tests); Harri rail card and tab (`BKRoute.harri`; Appearance hosts `CreativeStudioView` unchanged); the Workbench Dashboard on the feed (`BKDashboardScreen.swift`). Rename by allow-list in Workbench view text only.
- Lane S5 (`bk2/s5-roundtable`, 23a52d8 … a367393): one Roundtable screen with a Classic | Table switch (`BKRoundtableScreen.swift`); Classic hosts `RoundtableView` unchanged; Table is a new view over the existing `TableController` (nine engine stages, six seats, claims with the four real marks, 300 pt result panel, history, budget as caps then the receipt). Registry: one line. No engine file changed.
- Each lane had a fresh-subagent screenshot review and fix round 1 in its own worktree (S4: honest counters, Roundtable keys on empty states, empty-root state, pause time and next step, throttle; S5: stored editor and auditor seats, "not reached", run summary lines, Read the answer, caps wording, stage label fallbacks, overlay scrim).

**Merge and gate (2026-11-24).**
- Merging was refused by the project's own deny rule `Bash(git merge *)` (`.claude/settings.json`, committed at K). The owner ran both merges: 9e05a71 (S4), 8c7d294 (S5); no conflicts. DEFERRED 20.
- UI runs were blocked twice by the Mac, not the code: Automation Mode needed the owner's password (owner enabled it without authentication), then the Mac was in use ("Failed to activate application … Running Background").
- First full run on the merged tree: 19 tests, 1 skipped, 5 failures. Two were stale assertions from fix round 1 (Harri test02 still expected a Table run in Done today; Roundtable test04 read static text from `label` only). Three were the window resize: the restored window sat flush with the screen's bottom-right, so the corner drag landed on the hidden Dock and the Quick Note hot corner. Fixed in 4a7deed (resize helpers drag the top-left corner). Second full run: 19 tests, 0 failures, 0 skipped. Screenshots `qa/bk2/s4/01–10`, `qa/bk2/s5/01–13` from that run, true sizes (1280 × 800, Table 1400 × 920, minimum 980 × 752).
- Review round 2 (fresh subagent, both lanes, 23 images): round 1 mostly fixed; new problems fixed in 1562b3a (a cancel is "stopped", not a failure; today's queue slices use only a record's own time; no double period; no 0 s waits; seat words "not reached yet" and "stopped by you"; unchosen editor "Chosen after the drafts"; no-project wording). Leftovers: DEFERRED 22–24.
- Swift and Python after round 2: `bash scripts/build-mac.sh test` 718 tests, 1 skipped, 0 failures (691 + 10 S4 + 17 S5); `python3 -B -m unittest discover -s tests` 358, 1 error (baseline).
- Final UI gate after round 2 (1562b3a): `bash scripts/test-workbench-ui.sh` 19 tests, 0 failures, 0 skipped (Harri 4, Roundtable 7, shell 8). Screenshots `qa/bk2/s4/01–10` and `qa/bk2/s5/01–13` replaced from this run.
- Not rerun (speed plan): the classic native suite and the 12 extra UI scripts; they run after S6 and S7.

## Pre-section-5 fixes (2026-11-24)
Owner brief: fix leftovers from sections 3 and 4 before section 5 (DEFERRED 8, 12, 22, 23); no section 5 or S6 work. Worked on `bk2/workbench` directly, one commit per fix, nothing pushed or merged.

| Fix | Commit | What changed |
|---|---|---|
| Receipt heading (DEFERRED 23) | 508fa82 | Calls all cut off by the owner's Cancel are headed "Stopped by you" in ink; real failures keep red "Failed calls". Wording in Core (`RoundtableRunSummary.failureHeading`), unit test added |
| Dock title (DEFERRED 12, dock) | e2876b3 | `ButlerDock` gains optional `title` (default "Butler"); the Workbench passes "Harri". Identifiers, help keyword, prompt text, assets and `CreativeStudioView` unchanged |
| Status line during runs (DEFERRED 8) | b208ccb, 722dc06 | `ActivityFeed.liveProviders` from the activity model's live signals: teal "running now" only for a provider with a call in flight (table call or Classic turn); a seated provider with no call in flight keeps the ok square, "in a live run"; a live Work step shows one neutral "Work: a run is live" item (Work's flag names no provider). Dashboard provider rows use the same items. No probe at launch. Unit test added |
| Table under the dock (DEFERRED 22) | cca089c, 722dc06 | 20 pt more bottom padding; a static full-width "More below" strip under the Table scroll while content continues |
| Stage labels at 980 (DEFERRED 23) | 4f7a42a | Each label keeps `BKSpace.s6` clear after it (plus the 4 pt column spacing); falls back to four-letter labels, then tail truncation; no scale-down below 12 pt |

**Commands and results.**
- `bash scripts/build-mac.sh test` (after the review round, 722dc06): 720 tests, 1 skipped, 0 failures (718 + 2 new).
- `python3 -B -m unittest discover -s tests`: 358 tests, 1 error, the known `test_restore_fixture_is_separate_with_no_live_routes_or_production_delay`.
- `automationmodetool`: "This device DOES NOT REQUIRE user authentication to enable Automation Mode."
- `bash scripts/test-workbench-ui.sh`, first run (before the review round): 19 tests, 1 failure: the new test01 assertion could not find `table.moreBelow` (the scroll's `table.screen` identifier, applied after the overlay, replaced the cue's). An earlier attempt with an extra `-resultBundlePath` argument was rejected by xcodebuild before any test ran.
- `bash scripts/test-workbench-ui.sh`, final run on 722dc06: 19 tests, 0 failures, 0 skipped (Harri 4, Roundtable 7, shell 8). New assertions: the cue appears and goes at the end of the column; Claude reads "running now" or "in a live run" during a run and neither after it; a cancelled run's receipt has no "failed: " line.
- Screenshots: `xcrun xcresulttool export attachments` from the final run; all 23 of `qa/bk2/s4/01–10` and `qa/bk2/s5/01–13` replaced under the same names (every one shows the dock's new "HARRI" title). Corners carry a few unreadable pixels from behind the window, as before.

**Review.** One fresh-subagent screenshot review against the design spec and the truth map, one fix round (722dc06): "running now" was shown for every seated provider (fixed: in-flight calls only); the cue overlaid content and looked like a key (fixed: its own strip, no border); Dashboard rows kept the ok square during a run (fixed: same items). Not fixed, recorded in DEFERRED 12, 22, 25 and 26: the dock's Butler portrait and help topics, the result panel cut with no cue, dock state colours as decoration, three treatments of an owner cancel, a mixed failure list, the paused-stage colour, Convene as primary while paused, the "0 of 1 saved records" sentence, no running item for OpenRouter or Ollama.

**Not covered.** The classic native suite and the 12 extra UI scripts were not rerun (speed plan: after S6 and S7); the classic dock keeps "Butler" by its default parameter, checked in code only. The four-letter and truncation fallbacks of the stage bar are not pictured (full names fit at 980 with the new gap). The neutral "Work: a run is live" item has no screenshot.


## Section 5: S6 Work (2026-11-24 12:50)
**Plan.** Section 5 builds S6 only if `docs/bk2/OWNER_CHOICES.md` says "S6: build". It says `- S6: skip` (owner, 2026-11-24, after asking what S6 was), so nothing is built and the section stops.

**Result.**
- Before recording the skip, the lead checked the owner-run "pre-section-5 fixes" session (508fa82 … 737eb83): no off-limits path changed; the classic `ButlerDock` call (`BeanieKitApp.swift`) passes no title, so the classic shell keeps "Butler"; `bash scripts/build-mac.sh test` rerun by the lead: 720 tests, 1 skipped, 0 failures; `python3 -B -m unittest discover -s tests`: 358, 1 known error; that session's final `bash scripts/test-workbench-ui.sh` result bundle (finished 12:44, after its last code commit 722dc06 at 12:19) reads Passed, 19 of 19, 0 skipped.
- Recorded: the owner's `OWNER_CHOICES.md` line committed as written; a dated addendum to the bk2 owner decision in `docs/DECISIONS_AND_OPEN_QUESTIONS.md` (Work keeps today's screen inside the shell).
- Work is unchanged since section 2: the existing `ProjectWorkArea` screen hosted in the Workbench shell, same approvals and identifiers.
- Not run: the classic native suite and the 12 extra UI scripts (the plan runs them after S6 and S7; with S6 skipped, they run once in section 6).

## Section 6: S7 final check (started 2026-11-24)
**Plan.**
- Stage table above brought up to date (it still said S4 to S6 "not started"; the blocks below already recorded them).
- New test file `tests/NativeUI/WorkbenchTourTests.swift` (bk2, joined by `scripts/test-workbench-ui.sh`): every rail screen, both sides of the Roundtable switch, the screen finder and the Settings window at 1280 × 800, 1440 × 860 and 980 × 700; one fixture table run's result, Dashboard and Harri at the same sizes; the classic shell for comparison. Shot names carry the size the window really reached (the Workbench minimum height is 752, DEFERRED 11). No product code is planned; fixes only from the review.
- Suites, one at a time, the Mac idle: `bash scripts/build-mac.sh test`; `python3 -B -m unittest discover -s tests`; `bash scripts/test-workbench-ui.sh` (Workbench shell); `bash scripts/test-native-ui.sh` (classic shell); the extra UI scripts from `BASELINE.md` (classic shell, fixture roots); `scripts/test-ui-worker-preview.sh` needs a candidate folder from an approved live run and is recorded as not runnable, as in the baseline. Never `scripts/test-approved-*.sh`.
- Screenshots: `qa/bk2/s7/`, exported with `xcrun xcresulttool export attachments` from the Workbench run.
- Review: one fresh subagent on the screenshots with the spec, the truth map and the fixed checklist; one reviewer pass over the whole branch diff against `roundtable-v2`. At most two fix rounds.
- Ends with `docs/bk2/BUILD_REPORT.md`.

**Result.**
- Commits, oldest first: ae85050 (plan, tour test), ebececa (code review fixes: Guardian loads in the Workbench, title bar after a project switch, only the newest paused run can be resumed, seat tiles follow the edited table), 153f668 and 90a2f77 (DEFERRED 27 to 30), 93d59c4 (lessons), fdea3ec and dfa3322 (reopen-alert dismissal, superseded), 8a56eb4 (Workbench UI tests launch with `-ApplePersistenceIgnoreState YES`), 69ee589 (screenshots), 0343c37 (home folder rows redacted), 29f7698 (screenshot review fixes, DEFERRED 31 to 33), 251d5d7 (screenshots retaken), then the report commit.
- `bash scripts/build-mac.sh test` on 29f7698 (after `touch macOS/BeanieKit/*.swift`): 721 tests, 1 skipped, 0 failures.
- `python3 -B -m unittest discover -s tests` on 251d5d7: 358 tests, 1 error, the known `test_restore_fixture_is_separate_with_no_live_routes_or_production_delay`.
- `bash scripts/test-workbench-ui.sh`: 22 of 22, 0 skipped, on 8a56eb4 (17:38) and again on 29f7698 (21:46 to 22:14, evidence `/private/tmp/beaniekit-workbench-ui.Lkp35Z/WorkbenchScreens.xcresult`).
- `bash scripts/test-native-ui.sh` (classic shell, 18:05 to 18:40): 19 tests, 1 skipped (test11 by design), 0 failures, same as the baseline.
- Extra UI scripts, 18:40 to 20:00, one at a time: auto-team 2 of 2, butler-motion, guardian-batch, source-preview, work-preview and workspace-switch guards pass; archive-plans 3 of 3, guardian-copy 3 of 3, guardian-failure 3 of 3, guardian-lab 3 of 3 fail and guardian-restore, local-history cannot stage, all exactly as in the baseline; ui-worker test01 fails as in the baseline; creative 19 of 63 fail, the 16 baseline failures plus test03, test19 and test54. Those three fail the same way on `roundtable-v2` 02de870 in a detached worktree (`.claude/worktrees/s7-ab`), so they are not caused by this branch (DEFERRED 34). `test-ui-worker-preview.sh` not run (needs an approved live candidate); `test-approved-*.sh` never run.
- A test app left by an earlier stopped run (started 15:31) stayed open through the chain; it was closed at 20:15. The creative and UI-acceptance test apps' saved window frames were moved for the A/B and restored to their old values.
- Reviews: code review of the whole branch (4 important findings, fixed in ebececa); fresh-subagent screenshot review (fixed in 29f7698, leftovers DEFERRED 31 to 33). The fixes are visible in the retaken shots 27 and 34 (Done today wording, chart caption, time under each feed row at 980 wide) and 25 (Settings padding).
- Screenshots: `qa/bk2/s7/01–38`; Guardian shots 02, 10, 18 redacted; 26 came out identical to 25 (Settings reopens on its last tab).
- Report: `docs/bk2/BUILD_REPORT.md`. Deferred: rows 27 to 34.

