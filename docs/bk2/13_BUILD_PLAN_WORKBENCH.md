# BeanieKit 2.0 "Workbench" build plan (version 2, after critique)

Date: 2026-11-23. Replaces draft 1 (`13a_…superseded.md`). Critique: `14_BUILD_PLAN_CRITIQUE.md`, written by a separate reviewer that read the repo. I accepted all ten of its ranked changes. What changed is listed at the end.

## What this build is
A new shell and look for the app that exists, three screens rebuilt on real data (Dashboard, Roundtable, Work), and Harri's base. Engines, approvals, backups, Guardian and saved data stay exactly as they are. Nothing is shown that the app cannot back with real data.

## Scope
| In | Out |
|---|---|
| Tokens, bundled fonts, Workbench components, component gallery | Harri's model, hosting, channels, a backup server |
| New shell as chrome around the existing screens | Studio features (empty tab that says so) |
| Harri base: rail card, feed tab, rename in view text | Live agent engine in the Work screen (only the kickoff trial K4 runs) |
| Dashboard on a derived activity feed | Rule amendments 1 to 5 |
| Roundtable: Classic and Table in one screen, new table view | Findings → Plan → Prompt, "Send findings to Work", M4 benchmark |
| Work: task list and task page in the new style over the existing flow | Merging to `main`, pushing, new Guardian features, sound |

## Size and shape
The reviewer estimates 60 to 85 hours of agent time. That is several Claude usage windows spread over days, not one night. The stages are ordered so the run can stop after any stage and leave a working app:

| # | Stage | Result when it lands | Hours | Risk |
|---|---|---|---|---|
| K | Kickoff with the owner present (new, 20:46) | installs, sign-ins and the engine trial are done while you can click | 1–2 | med |
| S0 | Baseline and backup | known-good starting point | 2–3 | med |
| S1 | Truth map and decisions entry (documents only) | the build knows what is real | 1–2 | low |
| S2 | Tokens, fonts, components, gallery | parts exist, no screen changed | 8–12 | med |
| S3 | Shell as chrome around the old screens, flag off until it passes | app looks new everywhere, everything still works | 12–18 | high |
| S4 | Activity feed, Harri base, Dashboard | one place shows needs you / running / failed / done | 9–14 | med |
| S5 | Roundtable screen | Table and Classic in the new design | 10–16 | high |
| S6 | Work screen | task list and task page in the new design | 14–20 | high |
| S7 | Final check and report | evidence and a list of gaps | 3–4 | low |

The stages are grouped into six sections with a hard stop after each (see below).

## Kickoff stage K: everything that needs you, done first
Owner decision 20:46: things that need installs or sign-ins move to the start, and the owner allows the settings changes the run needs. Stage K runs in a normal attended session. If you are not there, the work waits at K and nothing else starts.

| Step | What happens | Needs you for |
|---|---|---|
| K1 | Signing identity "BeanieKit Dev" created, app rebuilt and opened once | Keychain and certificate dialogs |
| K2 | Every baseline test script run once | macOS Accessibility and UI-testing prompts |
| K3 | Design tools at project scope: each tool's README and hooks are shown to you, then installed if you say yes (Impeccable, frontend-design, interface-design, SwiftUI Pro if the licence allows, XcodeBuildMCP) | approving each install, the `.mcp.json` trust prompt |
| K4 | Engine trial in a throwaway folder outside the repo: Codex app-server over stdio, one thread that streams, asks for one file-change approval, shows the diff. You answer the approval yourself | Codex sign-in, the approval click |
| K5 | Optional: claim the Max API credit and store the key in the Keychain | Console sign-in |
| K6 | Notes in `docs/bk2/KICKOFF_REPORT.md`; the session carries on with section 1 by itself | nothing |

K4 is a trial, not the Work screen. Its notes decide how the later live-agent pass is planned. Work in this build is still the task page (stage S6).

## Sections: clear targets and clean breaks (owner decision 21:06)
The build is cut into six sections. Each one ends at a hard stop: tests green, work committed, a one-page report written, the session idle. Between sections the Mac is free and the app works. Nothing starts the next section except the owner typing its start line.

| Section | Contains | You get | Agent hours | Needs you |
|---|---|---|---|---|
| 1 Preparation | kickoff K, S0 backup and baseline, S1 truth map and decisions entry | everything installed, signed in, backed up and measured | 4–7 | yes, for the first 1 to 2 hours |
| 2 Look and shell | S2 tokens, fonts, components; S3 new shell around the existing screens | the app looks new everywhere and everything still works | 16–24 | no |
| 3 Harri and Dashboard | S4 activity feed, Harri card and tab, Dashboard | one place shows needs you, running, failed, done | 8–12 | no |
| 4 Roundtable | S5 one screen for Classic and Table, new table view | Roundtable in the new design | 9–14 | no |
| 5 Work tab | S6 task list and task page, or skipped | Work in the new design | 12–18 | one decision before it starts |
| 6 Final check | S7 all suites under both shells, full screenshots, build report | evidence and a list of gaps | 3–4 | no |

Start lines: `start section 1` … `start section 6`. Inside a section, `continue section N` after a usage-limit stop. Sections 3 and 4 do not depend on each other; `start sections 3 and 4 together` runs them as the two lanes from the speed plan.

Each section ends by writing `docs/bk2/SECTION_<n>_REPORT.md`: what was built, test counts, screenshots, what was deferred, how long it took, and what the next section will do. Then it stops and says so.

Section 5 decision: when section 4 is done the owner chooses between the task page now and waiting for the live-agent pass. The kickoff engine trial notes (K4) and the measured pace from sections 2 to 4 are the inputs.

## Speed plan (added 21:10 after a speed check)
Evidence: the previous unattended build on this repo (Roundtable v2 plus its fix pass) made 61 commits and about 22,700 added lines between 22 Nov 22:28 and 23 Nov 15:39, roughly 13 active hours. That pace suggests the reviewer's 60 to 85 hours is on the cautious side, though interface work with screenshot review is slower per line than engine code.

| Change | Saves | Cost or risk |
|---|---|---|
| **Screen registry in S3.** Each new screen plugs in through its own `BK*Screen.swift` file and one registry file; `BeanieKitApp.swift` is not edited again after S3 | makes the next row possible | a little more design in S3 |
| **Two lanes after S3.** S4 (feed, Harri, Dashboard) and S5 (Roundtable) run at the same time in separate git worktrees, each on its own branch from the S3 commit, merged into `bk2/workbench` one at a time with the full gate after each merge. The repo already allows `git worktree` and was built this way last time | 10 to 16 hours of calendar time | uses the session limit faster; UI tests never run in both lanes at once (one lock file) |
| **Focused tests while building.** During a stage only the tests for the files touched; the full Swift, Python and new-shell suites once at the stage gate | several hours over the run | none if the gate stays |
| **Gallery shows only states that are used.** Not 28 components times 5 states | 3 to 5 hours | none |
| **Extra UI suites (86 tests) are baselined once in kickoff K2** and rerun only in S7 | 2 to 4 hours | a regression there is found later |
| **One screenshot review per stage**, 12 images at most, second round only for failed items | 3 to 6 hours | none |
| **Run heavy stages overnight Finnish time** | fewer limit stops | none |

**Recommended scope cut, owner's call:** leave the Work screen out of this build apart from the new shell and colours. S6 is the largest stage (14 to 20 hours) and builds a task page that the live-agent pass will replace. With the cut, Work looks consistent and keeps working exactly as today.

Revised estimate with these changes: 40 to 60 agent hours with S6, 28 to 42 without it. The first three stages will show the real pace.

## Rules for the run (these go into the prompt word for word)
1. **Old shell is the regression harness.** Launch variable `BEANIEKIT_SHELL=classic|workbench`. All existing test suites run with `classic` and must pass unchanged. No existing test file or fixture script is edited. Tests for the new shell are new files.
2. **Truth map before any screen.** `docs/bk2/TRUTH_MAP.md` marks every mockup element real, derived or absent. Absent elements are not built and show nothing. Reviews score against the truth map and the design spec, not against the picture.
3. **Off limits.** No edits to `Sources/BeanieKitCore/{WorkMutation*,SourcePatch*,MultiFile*,WorkBundleFiles,WorkBuild,WorkCapabilities,WorkResultReview,DecisionWorkIntent,Guardian*}.swift`, `macOS/BeanieKit/MultiFileLibrary.swift`, the library class in `SourcePatchView.swift`, `guardian/`, `UIWorkerCandidateSurface.swift` and the other UI worker contract sources, `creative/pixel_font.py`, `.claude/settings.json`, anything outside the repo except the backup folder `~/BeanieKit-backups/`. Existing approval sheets are reused as they are.
4. **Shell guards survive.** The new root view keeps `requestQuit`/`stopLiveBeforeQuit`, `WorkshopStopCommands`, the global Stop items, `navigationAvailable`, `.id(projectScopeKey)`, the project-switch guards, `ButlerWorkspaceFeed` and `MultiWorkFeed`. A test proves Stop and Quit behave the same under both shells.
5. **Feed is derived.** One read-only `ActivityFeed` in BeanieKitCore builds rows from saved runs, attempts, checks and mutations plus live signals. No new table, no change to saved data. A "needs you" row exists only for a request pending in this session or a paused run. It opens the existing sheet and never restores or grants an approval.
6. **New files stay flat.** `macOS/BeanieKit/BK*.swift`, no subfolders, because fixture scripts copy the folder flat. Lines that fixture scripts patch by exact string stay unique.
7. **After stage K: no installs, no downloads, no sign-ins, no live model calls.** Fonts and references are already in `docs/bk2/`. Never run `scripts/test-approved-*.sh`.
8. **No Keychain reads at launch or in fixture mode.** Provider rows read stored state only.
9. **Screenshots** come only from a fixture workspace: XCUITest window screenshots exported with `xcresulttool`, plus an offscreen render of the component gallery. Never `screencapture` or `osascript`. At most 12 images per stage review.
10. **Gate.** Every stage: build, Swift tests, Python tests, new-shell UI tests, screenshot review by a fresh subagent with the fixed checklist, at most two fix rounds. Classic UI suites: after S3, S6 and S7.
11. **Undo** is `git revert` of the stage commit. Never `reset --hard`, never `clean`.
12. **Never ask.** Anything that would need the owner goes to `docs/bk2/DEFERRED.md` with the safe default taken. Stop a stage (revert, log, go to the next independent stage) if: a Guardian, backup or restore test fails that passed in the baseline; a change would touch an off-limits path; the same failure survives two fixes; anything asks for a password, purchase or global setting.
13. **One writer per checkout.** Parallel work happens only as the two lanes in the speed plan, each in its own git worktree and branch. Subagents in the same checkout review; they do not edit. UI test suites run in one lane at a time.
14. **Ledger.** `docs/bk2/BUILD_LEDGER.md` after every stage. A new session reads it and continues.

## Stages
**S0 Baseline and backup.** Branch `bk2/workbench` from `roundtable-v2`. Backup `local-data/`, project databases and the model registry into `~/BeanieKit-backups/<date>/` with checksums, copy only, never overwrite. The repo's own `.gitignore` says backup data must not live in the repo, and the owner has allowed this one outside path. Record results of the three main suites and of the other 12 UI scripts (86 tests) as the baseline; a suite that fails today is recorded as "failed before the build" and is not a blocker later. Baseline screenshots from the fixture workspace through the existing `shot()` helper.

**S1 Truth map and decisions.** Verify every row of the supplied `TRUTH_MAP.md` against the code and correct it. Add one entry to `docs/DECISIONS_AND_OPEN_QUESTIONS.md`: Workbench shell and dark-only design supersede the MASTER_BRIEF sidebar list, the dark/light line and principle 6 for this build; PLAN_V3's "not touched" list is superseded for `Butler*.swift` views and `WorkshopNavigator.swift`; Studio is an empty tab; Butler is shown as Harri. Amendments 1 to 5 are not applied.

**S2 Tokens, fonts, components.** `design/tokens.json` and a generator for `BKTheme.swift`. Fonts as static TTFs in `Resources/`, registered at launch with `CTFontManagerRegisterFontsForURL` through `WorkshopAssets.bundle`. The pinned pixel font is not touched; extended glyphs come from the second file "Beanie Pixel Ext". Components as `BK*.swift`. Gallery screen under Settings › Developer, rendered offscreen for review. Old screens are not re-fonted in this stage.

**S3 Shell.** New root behind the flag: 52 pt bar under the real traffic lights (empty unified `NSToolbar`, drag area with `mouseDownCanMoveWindow`, full screen handled), rail, status line, Settings window. `NavigationSplitView` replaced by an `HStack` with one root size reader. The old screens are hosted unchanged. Existing shortcuts are kept (⌘1/2/3, ⌘K screen finder); nothing is rebound. Minimum window stays 980 × 700. Studio tab is an empty state. The flag turns on by default only when S3's gate passes; the old shell stays reachable in Settings › Developer and through the launch variable.

**S4 Feed, Harri, Dashboard.** First a pure move of `ButlerDock` out of `GuardianLabView.swift` into its own file, as its own commit. Then `ActivityFeed`, the Harri rail card and Harri tab (the feed, and the old appearance tools under Harri › Appearance), and the Dashboard: counters, queue, hour chart, provider rows with only what is stored, a log. Rename by allow-list of view strings only: all `butler.*` identifiers, the navigator keyword "butler", `CreativeBrief.roles`, prompt text, "Butler candidate portrait" and `Butler.png` stay. The cleaned sprite is the placeholder portrait in new views only.

**S5 Roundtable.** One screen with a Classic/Table switch. Stage bar shows the engine's real stages (charter, draft, review, gate, challenge, evidence, edit, audit, fix), grouped only if the grouping is lossless. Table with seats and screen. The claims panel appears only when claims exist (after edit). No packet animation without a real per-message event. Classic still reruns identically.

**S6 Work.** A task list and a task page showing the real steps: task, proposal, candidate, check, apply, review. Each step opens the existing approval sheet. No chat composer, no terminal pane, no "Always allow"; ⌘↵ never approves apply or rollback. The `onDisappear` and model-change invalidation hooks are kept and covered by a test. The existing multi-file fixture runs end to end from the new view, including cancel and reopen without approval.

**S7 Final.** All suites under both shells, full screenshot set at 1280 × 800, 1440 × 860 and 980 × 700, reviewer pass, `docs/bk2/BUILD_REPORT.md`: what passed, what was deferred, every known gap, and how to switch shells.

## What the owner does
Once at the start: sit through kickoff stage K (1 to 2 hours, see `17_OWNER_PREFLIGHT.md`), then start each section with one line. During: type "continue" if a session stops on a usage limit, and stay off the Mac while UI tests run. After: read `BUILD_REPORT.md` and `DEFERRED.md`.

## What changed from draft 1
| Draft 1 | Version 2 | Why |
|---|---|---|
| "Identifiers kept" keeps tests alive | Old shell kept as the test harness, new tests in new files | Tests depend on launch screen, labels, shortcuts and route order |
| Dashboard and Harri read "the signal ledger" | A derived read-only feed | The ledger is in memory and forgets after 8 seconds |
| Reviewer compares with the mockups | Truth map first | The mockups show features that do not exist |
| Work as a chat thread | Work as a task page with the real steps | The engine is a reviewed proposal flow, not a conversation |
| Design tools installed in S1 | Moved to kickoff K3, with the owner approving each | Unattended installs break AGENTS rule 3 |
| Rule amendments applied | One decisions entry only | The amendments cover work this build excludes |
| Engine spike at the end | Moved to kickoff K4, the owner answers the approval | It needs a sign-in, and an agent must not answer another agent's approvals |
| Backup in the home folder | Backup in `~/BeanieKit-backups/`, allowed by an explicit rule | The repo forbids backup data inside it; the owner allowed this path |
| Everything unattended | Kickoff stage K with the owner first | Owner decision 20:46: installs and sign-ins up front |
| Fonts downloaded during the run | Fonts supplied in the handoff pack | No downloads unattended |
| Shell on by default | Off until S3 passes | A cut-short run must leave a working app |
| Harri after the screens | Harri with the Dashboard, early | Same data model, most visible gain |

## Still unverified
Whether the 86 extra UI tests pass today; whether Claude Code auto mode is available on the owner's plan; how CoreText treats the bundled fonts in the SwiftPM bundle; files the reviewer did not read (`TableChairs`, `TableResultView`, `LiveRoundtableView`, Guardian views).
