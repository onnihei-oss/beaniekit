# M11 readiness checklist: "done, ready for daily use"

Date: 2026-11-30. Base: `v0.10.0`. Scope (owner decision, M11): daily use on the owner's Mac. Making the repository public stays out.

Sources: five independent read-only reviews, none of which saw the others' findings:
- functional completeness (Sonnet);
- reliability (Sonnet);
- install and docs (Sonnet);
- test gate and Classic removal (Sonnet);
- design (Fable).

Plus direct evidence collected tonight: live run 1 and the local-history result bundle. Fable then reviewed this list adversarially. Its dissent is kept under "Dissent".

Status values: `todo`, `done` (with evidence), `deferred` (with reason), `owner` (needs the owner's decision; not done tonight).

## Evidence already in hand

- **Live run 1** (`roundtable-live run`, the app's Table engine and providers; seats `claude-opus-5-5` and `gpt-6.2-sol`; subscription only; $0 cap enforced by the budget file):
  - complete: 7 calls (two drafts, two reviews, edit, audit, fix), no call errors;
  - 93 829 tokens, 236 s.
- **Local-history failure, root cause from the result bundle.** The "Local AI readiness…" button (`local.open`, y 1040–1064) sits below the visible bottom of `roundtable.contents` (y 1032). The test clicks it without scrolling, so the click lands on the dock. It is a test fault.

## Must pass for "done"

### Docs and install (D)
| ID | Item | Status |
|---|---|---|
| D1 | README.md opens with the current state (v0.10.x, Workbench default, Studio hidden, notifications, Guardian Trash moves, live Claude/Codex seats), then "Daily use", then "Developing"; the v1.x narrative moves to `docs/HISTORY.md` | done: README current state, Daily use, Developing; old text in `docs/HISTORY.md` |
| D2 | START_HERE.md becomes a short daily-use page: build and install, first launch, where data lives, troubleshooting | done: `START_HERE.md` daily-use page; backup copies `local-data/`, `local-config/`, `outputs/` and the spend ledger |
| D3 | `docs/FEATURE_STATUS.md` gets a dated current-state table at the top | done: dated current-state table |
| D4 | `scripts/install-app.sh` + `just install`: builds the release bundle from the main checkout only (refuses `.claude/worktrees/`), quits the running app, copies to `~/Applications/BeanieKit.app`, verifies the signature, prints the version | done: refuses linked worktrees (`.git` file) and `.claude/worktrees/`; verifies the new bundle before the old one goes to the Trash; `--dry-run` |
| D5 | The bundle version comes from the CHANGELOG head, not a fixed 0.2.0 | done: `make-dev-app.sh` reads the CHANGELOG head |
| D6 | Troubleshooting covers: Claude/Codex sign-in (`claude auth login`, `codex login`), CLI not found (searched paths), `/usr/bin/python3` needs the Command Line Tools, logs (`log show`), module-cache build errors (`BEANIEKIT_SCRATCH`), where data lives and how to back it up | done: README Troubleshooting |
| D7 | Document that `BEANIEKIT_ROOT` (and `build-mac.sh run`) opens the Classic shell; daily use is the installed bundle | done: README "Classic shell" |

### Functional (F)
| ID | Item | Status |
|---|---|---|
| F1 | Work: when Toolbox setup is required, show an "Open Toolbox" key beside the message (`MultiFileWorkView.swift:58,73`) | done |
| F2 | Workbench launch and ⌘2 open Roundtable on the Table unless the owner chose Classic | done |
| F3 | Table result offers "Create Work task…" after a confirmed decision, as Classic does | done: the Table result also shows the Work task status, so a refusal is not silent |
| F4 | Quit asks Save / Discard / Cancel when a Roundtable session has unsaved changes; ⌘Q during a live run asks before cancelling | done in M12 for runs (owner decision, 2026-12-01): quitting during a run asks Keep running / Stop run and quit. The unsaved-edits prompt was not asked for and is unchanged |
| F5 | Failure texts name the real keys ("Resume run", "Wait and try again"); Claude `accessRejected` says to run `claude auth login` | done: receipt wording follows the run state and names only keys on screen |
| F6 | Remove the permanently disabled "Run web team · unavailable" key | done |
| F7 | Harri feed: "Show 20 more" past the 20-record cap | done |
| F8 | Plain language instead of developer wording on normal screens (Table footer storage path, Storage review "own checkout", Settings › Engine text); paths only under Developer | done in the Workbench: notices show `outputs/roundtable/<file>`; Classic still shows full paths |
| F9 | A clear "BeanieKit folder not found" state with Choose folder…, instead of "Opening project context…" forever | done: Choose folder… is remembered (cleared when it stops validating); Settings › Engine says when the folder was chosen by hand |
| F10 | "Save to project" is relabelled to say where it saves (BeanieKit outputs); no new write path into the owner's project (rule 5) | done: "Save to BeanieKit outputs" |
| F11 | A cost cap of exactly 0 stops a subscription-only table before its first call (`TableEngine.swift:306`) | dropped: no app path creates a cap of 0 (a cap exists only with an OpenRouter seat, `TableProtocol.swift:394-396`), and tests pin the money guard. Only `roundtable-live` hit it |
| F12 | Dock "Workshop" key and ⌘K use the rail's names ("Appearance", "Roundtable", "Guardian") | done: dock key and ⌘K say "Appearance"; since M12 (owner decision) so do the breadcrumb, screen title, Workspace menu and window title |

### Reliability (R)
| ID | Item | Status |
|---|---|---|
| R1 | One unreadable run row no longer hides the session's other runs; the UI says how many could not be read | done: unreadable rows are counted, not hidden; a refused start keeps the shown run and says to start a new session |
| R2 | A save failure after paid calls shows its real reason (50-run cap, 1 MB record, disk full) | done |
| R3 | A timed-out sign-in probe reads as a timeout ("try again"), not as "not signed in" | done: Python probe and Swift `beforeModelRequest` both treat a sign-in timeout as before the model request |
| R4 | On launch, a run found interrupted gets one clear notice that its last call may have been billed | done: an interrupted run says its last call may already have been billed (Table panel, Harri feed); the newest interrupted run of a session shows as needs-you, so the rail lights at launch |
| N1 | Notifications show while BeanieKit is frontmost (`UNUserNotificationCenterDelegate.willPresent`; none exists today) | done: `BKNoticeDelegate.willPresent` |

### Test gate (G)
| ID | Item | Status |
|---|---|---|
| G1 | local-history passes: scroll `local.open` into view before the click | done: reveal-then-click helper |
| G2 | creative test13 passes (diagnose from its result bundle; test fix or a non-truncating label) | done: app fix. A cancelled Appearance worker reads back its saved "cancelled" result outside the cancelled task (`UIImplementationView.swift` `reload()`) |
| G3 | Flaky creative 39, 56 and auto-team use a wait-until-hittable click | done: wait-until-hittable clicks |
| G4 | The 16 Butler-rig skips are deleted; behaviour still shipped (reduced motion, Quit/reopen) keeps a Harri-dock test | done: 16 retired tests deleted; `test70HarriDockIsAtRestAfterQuitAndReopen` added. Reduced motion has no test hook left (coverage gap, recorded) |
| G5 | The whole gate is green with no "known failures" excused, run once in full with flakes rerun once at most; the six seed tests (41–46) are reported as skipped by design. About 15 suites still certify the Classic shell (they launch with `BEANIEKIT_ROOT`); the Workbench suites certify the daily shell | done, with one named exception: creative tests 39 and 56 fail in the full chain and pass alone (known since 28 Nov, state left by earlier tests); see M11_REPORT, Results. Fixed in v0.11.1: the full creative chain passes with 0 failures. The first gate's 28 failures came from an orphaned test process, not the app |

### Visual (V), Fable's definition of visually done
| ID | Item | Status |
|---|---|---|
| V1 | No text under 12 pt and no monospaced sentences: `WorkshopType` moves to Atkinson 14/12 (`UIWorkerCandidateSurface.swift:109-116`, owner allowed), and mono stays only for paths, code and numbers | deferred: `UIWorkerCandidateSurface.swift` is in the Appearance worker's source hashes (saved jobs refuse after a change), it compiles standalone for the preview where Atkinson isn't registered, and ~460 text sites growing from 10–11 to 12 pt would reopen the overflow class of test failure G1 just fixed. Do it in a supervised slice, ideally after the Classic shell is gone |
| V2 | Table seats keep full contrast while running (`BKRoundtableBoard.swift:282`) | done: seats keep contrast; the controller refuses seat changes during a run and the seat key does not open its list |
| V3 | Empty seats show one label line, so the bottom row isn't clipped (`BKRoundtableBoard.swift:222-223`) | done |
| V4 | Work's view switch is a segmented switch with one trailing key (`BeanieKitApp.swift:829-833`) | deferred: polish; `work.multi` / `work.legacy` are queried as buttons in the creative tests |
| V5 | Storage review uses Workbench type and a picker key (`StorageReviewView.swift`) | deferred: restyles the 1066-line screen that drives Trash moves; needs a populated fixture first |
| V6 | Colours only from tokens: `.orange` / `.red` become `BKColor.state(.needsYou/.failed)` | deferred: 76 sites across screens; low daily-use value per gate risk |
| V7 | Roundtable › Classic groups its keys into labelled panels | deferred: styles the non-default Classic mode |
| V8 | Hosted sheets get Workbench group boxes and checks (`bkSheetChrome`) | deferred: tests query these as checkBoxes and popUpButtons (`butler.motion`, `butler.avatar`, `bk.settings.notify.*`, `plans.kind`, `team.*`, `memory.source*`, `work.source*`) |
| V9 | One page inset (20) on every rail screen | deferred: touches every screen; owner decides the header (pixel title or none) first |

## Owner acceptance (the step that makes it "done")
- **A1.** Install with `just install` from the main checkout (not during a run). Then, from the installed app: one live Table run; press Pause, quit, reopen and press Resume run; and see one notification. Since M12, ⌘Q during a run asks first, and Stop run and quit can't be resumed, so pause first. A force quit mid-run shows the R4 notice on reopening. Tonight's live evidence comes from the `roundtable-live` CLI on the same engine, not from the installed bundle.

## Owner decisions (not done tonight)
- **Quit behaviour (F4).** Ask before ⌘Q cancels a live run, and before quitting with unsaved Roundtable edits.
- **Engine and binary drift.** The installed app runs the checkout's Python engines on every call, so a branch switch or merge changes them under an older binary without warning. Record the commit at build and warn on mismatch, or document "reinstall after updating the checkout" (documented tonight).
- **Work's model run** is one 60 s call with a 4000-byte reply (`MultiFileService.swift:30`, `MultiFileWork.swift:42`): fine for small tasks, not for large ones.
- **Signing identity.** Ad-hoc signing loses Keychain "Always Allow" on every rebuild. That matters for OpenRouter seats, whose Keychain read times out after 10 s. Daily use without the "BeanieKit Dev" certificate should stay subscription-only.
- **Sheet corners.** Accept the system sheet corners as a written spec exception, or build in-window modals. `presentationCornerRadius(0)` has no effect.
- **Page titles.** Pixel title on every screen, or on none.
- **Harri › Appearance** still shows the superseded Workshop v1 palette and brief. Hide it, or retheme it.
- **Provider turn folders** (`local-data/roundtable/team-turns/`) are never cleaned, and they keep prompts. Cleaning means deleting the app's own scratch files, which needs a deletion approval under rule 4.
- **Data location** (in the checkout, not Application Support). Signing identity ("BeanieKit Dev" certificate). Project rename and archive.
- **Harri art** is a placeholder.
- **Keep-awake during a run.**

## Classic shell
The owner approved removal if the classic-only suites move to the Workbench and pass. The gate reviewer recommends against doing it unattended. The work is about 15 suites, a rewrite of the navigation helpers, and several 80-minute creative runs to settle layout. The current red tests also had no known cause until tonight. Plan: attempt it only after G5 is green, starting with step 1 only (run the suites in the Workbench). If they aren't green by morning, Classic stays and the reason is recorded.

## Dissent
Fable's adversarial review (kept as written, in short). Finishing this list would justify "the checklist merged and the gate is green", not "ready for daily use":
- the only live evidence is a CLI run;
- the gate mostly tests the Classic shell, which the owner won't use;
- nobody has installed and used the bundle;
- the visual block is the largest, riskiest and least daily-use-relevant work.

Its recommendation was: do D, F (without F11, with F4 handled carefully), R, G and V2–V3; defer V1 and V4–V9; call it ready only after the owner's installed-bundle acceptance run (A1).

**Adopted.** F4 also moved to owner, because no safe unattended form exists. Fable's design reviewer (R5) still rates V1 the most visible remaining fault. That disagreement is kept: V1 is deferred for risk, not because it doesn't matter.

## Review after the work
Two independent reviews checked the finished work against this list. Neither saw the other's verdict.
- **Round 1 (Sonnet, from code).** R4 failed: its new text could never show. Partial: V2 (seats changeable by keyboard during a run), R1 (dead end after unreadable runs), F3 (silent failure), F5 (receipt keys), F8 (full paths), F9 (choice not remembered), R3 (Swift side), D4 (install ordering). All were fixed on `m11-fix`.
- **Round 2 (Fable, adversarial).** It closed 7 of 11. It found a new fault: a refused start showed as "interrupted, may have been billed", with a Resume key that looped (N1). Smaller items: R4 was passive at launch (N3), receipt wording by state (N4), the seat list still opened by keyboard (N5), remembered-folder hygiene (N6), backup missed the spend ledger (N8), ⌘K still said "Workshop" (F12), and A1 couldn't pass as written (N2). All were fixed or reworded.

Dissent kept from round 2:
- The checklist being met still isn't daily use. Nobody has installed and used the bundle, and A1 is the real test.
- Classic screens still print full paths.
- The ⌘3 breadcrumb, screen title and menu say "Workshop" while the dock and ⌘K say "Appearance".
- ⌘Q during a run cancels it (F4).
