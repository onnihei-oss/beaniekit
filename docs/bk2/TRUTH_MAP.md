# Truth map (verified in S1, 2026-11-24)

This is the verified version of `16_TRUTH_MAP.md` (rule 2). Where they differ, this file wins. Every row was checked against the code on `bk2/workbench` (source identical to `roundtable-v2` 02de870). Status: **real** (stored or live data exists today), **derived** (computed from stored data; the computation is new code), **absent** (no data; not built, shows nothing). "Changed" marks rows whose status or note differs from the supplied map.

Rules that follow from it, for every stage:
- No figure without a stored or live source. Where a mockup shows a number the app cannot measure, show the words in the "Show instead" column or leave the element out.
- New code never reads the Keychain at launch or in fixture mode. The only allowed Keychain touch for a "stored" LED is `OpenRouterKeyStore.presence()` (attributes only, `kSecUseAuthenticationUIFail`), and only outside fixture mode and not at launch.
- `ActivityFeed` does not exist yet. It is built in S4 as a read-only derivation; the rows below say what it may read.

## Shell
| Element | Status | Evidence | Show instead / note | Changed |
|---|---|---|---|---|
| Project picker | real | `ProjectSelector.swift:28`, toolbar item `BeanieKitApp.swift:345` | reuse as is | |
| Breadcrumb | derived | `currentProjectTitle` `BeanieKitApp.swift:39` plus the selected route | new view text only; no breadcrumb exists today | yes |
| Stop key | real, partial | `WorkshopStopCommands` `BeanieKitApp.swift:455-464`: enabled by `library.liveRunning` (Classic live run) or the source / multi-file worker; `cancelLive()` also cancels a table (`RoundtableLibrary.swift:420`) | keep exactly today's enablement; a running table keeps its own Cancel and Pause (`TableView.swift:212-217`). Quit covers tables through `hasPendingLive` (`BeanieKitApp.swift:97`) | yes |
| Model and permission pickers in the bar | absent | Work attempt carries its own `model` (`MultiFileWork.swift`); no permission picker anywhere | not built | |
| Status line: local Ollama | real, loopback call | `LocalStatus` `TableLocalStatus.swift:4`; filled by `LocalAIAdapter.readiness()` (`LocalAI.swift:170`) over loopback HTTP | starts as "checking"; never blocks launch; fixture mode uses the fixture value | yes |
| Status line: Codex "found" | derived | `LiveExecutables.discover()` `LiveRoundtable.swift:149`, file checks only | "Codex CLI found" / "not found"; never "signed in" | yes |
| Status line: Claude "found" | derived | `claudeCandidates()` `LiveRoundtable.swift:125` is file checks; sign-in needs `ClaudeDiscovery` which runs a probe process (`ClaudeDiscovery.swift:64`) | "Claude CLI found"; the probe runs only where it runs today (Table screen load, `TableController.swift:482-485`) | yes |
| Status line: OpenRouter "key stored" | derived, Keychain attributes | `OpenRouterKeyStore.presence()` `OpenRouterKeyStore.swift:35-47` | "key stored" / "no key"; not at launch, never in fixture mode, never `OpenRouterKeychain` (reads the secret) | yes |
| Status line: Codex "31% of 5h" | absent | `TableQuotaStore.swift:5-50` stores only a limit-hit record (`until`, `at`) per provider in UserDefaults | "limit reached, resets 17:05" from `TableQuotaStore.reason()` when an entry is current; otherwise nothing ("no live gauge") | yes |
| Status line: OpenRouter "€0.41 of €9.20" | absent | `TableMoney.swift:49` is formatting and the ECB rate cache; no month spend stored. Per-run cost is in each saved run (`TableCall.costUSD`, `TableProtocol.swift:1090`); `keyLimitRemaining` is cached under 24 h (`TableController.swift:470`) | nothing in the status line; per-run cost stays on the run's receipt | yes |
| Status line: A backup server | absent | not found | not built | |
| ⌘K | real as the screen finder | `WorkshopCommands.swift:41` "Go to a screen…", field `navigation.query` `WorkshopNavigator.swift:88-90` | label "find screen", never "commands" | |
| Shortcuts | real | ⌘1/2/3 `WorkshopCommands.swift:57`, ⌘K `:41`, ⌘N `:34`, ⌘O `:35`, ⌘S `:38`, ⌘Q `:31`, ⌘. live cancel `LiveRoundtableView.swift:38` and job `BeanieKitApp.swift:524`, ⌘↵ and ⌘⇧↵ in the table approval `TableView.swift:172,190` | keep all; rebind nothing | yes (new row) |

## Dashboard
| Element | Status | Evidence | Show instead / note | Changed |
|---|---|---|---|---|
| Needs you / running / done counters | derived | live: `library.liveRunning`, `liveProgress` (`WorkshopDashboard.swift:37`), `tableRunning`, a table run with `state == .paused`; saved: records below | "needs you" only for a request pending in this session or a paused table run; no `ActivityFeed` exists today | yes |
| Queue rows | derived | table runs `roundtable_table_runs` (`RoundtableStore.swift:1311`); Work `work_records` kinds attempt/check/mutation (`:1114`, accessors `:1156`, `:1159`, `:1251`); tasks `project_work` (`:782`) | read-only | |
| Stage progress on a running row | real for Table, absent for Work | `TableStageRow.rows` `TableViewModels.swift:20-25` | Table only | |
| Hour chart | derived, partial | timestamps: `WorkAttempt/WorkCheck/WorkMutation.updatedAt`, `ProjectWork.createdAt/updatedAt`, `RoundtableSession.createdAt/updatedAt` (`RoundtableSession.swift:14-15`), Guardian jobs `createdAt/updatedAt`. `TableRun` has **no** start or end time; calls have only a duration | Table runs counted at their session's `updatedAt`, labelled as such, or left out of the chart; never an invented time | yes |
| Provider rows with live usage, Max API credit row | absent | see status line | "no live gauge" or leave the row out | |
| "Worth knowing" log | derived | saved `TableRun.error`, waits, substitutions, pauses (each with `at`), `TableFailureText`, `TableQuotaStore.reason()` | only saved failures and limits | |
| Guardian receipt row | real | copy and restore job records `GuardianCopyJob.swift:4`, `GuardianRestoreJob` (`copyReceiptHash`), tables `guardian_plan_copies` (`RoundtableStore.swift:415`), `guardian_plan_restores` (`:483`) | read-only link to the existing Guardian view; never an action | yes (was [?]) |

## Roundtable
| Element | Status | Evidence | Show instead / note | Changed |
|---|---|---|---|---|
| Stage bar | real | engine `TableStage` has nine cases: charter, draft, review, gate, challenge, evidence, edit, audit, fix (`TableProtocol.swift:12-14`); today's strip shows five (draft, review, challenge, edit with fix folded in, audit; `TableViewModels.swift:20`) | nine engine stages; grouping only if lossless (spec S5). Not the mockup's five labels | yes |
| Seats with model, role, state, cost | real | `TableSeatActivity` (`TableViewModels.swift`), `TableCall.state/costUSD/error` | | |
| Table screen "1 open claim" | absent | no live claims count | current stage name | yes |
| Round counter | derived, challenge only | `TableRun.challenge: [ChallengeRound]` with `round` (`TableProtocol.swift:1148`), `setup.challengeRounds` 0 to 2 | "challenge round 1 of 2" only while `run.challenge` is non-empty | yes |
| Packet per debate message | absent | the engine publishes once per finished call (`TableEngine.swift:6,118`) | at most one hop per finished call, if S5 chooses it; nothing per message | |
| Disputed claim panel | real after edit | margin notes (dissent, ruling) `TableResultView.swift:67`, built from `run.edit` (`TableViewModels.swift:178`) | hidden before edit | |
| Claims so far | real after edit, different categories | `ClaimMark`: verifiedSource, notVerified, agreedUnverified, reasoned (`TableProtocol.swift:1170`) | use the four real marks with their own names; "disputed" is a margin note, not a mark | yes |
| Findings, Plan, Prompt, "Send findings to Work" | absent as screens | saved result is `EditPayload` (title, answer, sections, claims, risks, alternatives) | show the saved result as today; no new Findings/Plan/Prompt flow, no Send to Work | note added |
| Budget: calls, spent, cap | real, before and after only | caps in the approval sheet (`TableView.swift:352-353,398`); final `TableReceipt` (`TableResultView.swift:205,249`) | caps before, receipt after; no live "spent so far" during a run | yes |
| Pause, Stop | real | Pause `TableView.swift:212`, Cancel `:217`, resume options `:224-230`, `TablePauseSheet` `:451` | | |
| "Add a note for both" | absent | only save name and question inputs (`TableScreen.swift:43,47`) | not built | yes (was [?]) |

## Work
| Element | Status | Evidence | Show instead / note | Changed |
|---|---|---|---|---|
| Thread list | real as saved tasks | `ProjectWork` (`ProjectWork.swift:76`), table `project_work` | | |
| Chat messages, composer, "Ask Roundtable" | absent | | not built | |
| Stage bar | derived | task `ProjectWork` → `WorkAttempt.state` generating/proposed/staging/staged → `WorkCheck.state` checking/built/reviewed → `WorkMutation` apply or rollback → `WorkResultSnapshot` review | six steps: task, proposal, candidate, check, apply, review | |
| Approval card | real as the existing sheets | existing sheets in `MultiFileWorkView.swift` | summary row that opens the sheet | |
| "Always allow", ⌘↵ approve | absent | | not built | |
| Diff | real | `WorkAttempt.diff()` ORIGINAL vs CANDIDATE, `MultiFileWorkView.swift:179` | | |
| Terminal | absent | | saved check records instead | |
| Worktree | absent | | | |
| Tests status | real as saved check summaries | `WorkCheck` (`MultiFileWork.swift:108`), receipts in `local-data/work-checks/<id>/` | | |

## Bad-day states
| State | Status | Evidence | Changed |
|---|---|---|---|
| Empty Work | real | no saved `ProjectWork` for the project | |
| Offline (local) | real | `LocalStatus.unreachable` (`TableLocalStatus.swift:20`) | |
| Provider not found | real | "Claude CLI not found on this Mac." / "Codex CLI not found on this Mac." (`TableController.swift:346,349`) | |
| Seat failed, run stopped | real for Table | `TableCall.state == .failed`, `TableRunState` failed/cancelled/interrupted/usageLimit/usageUnknown (`TableProtocol.swift:1073`), titles `TableView.swift:259-265` | |
| Approval expired | real as an error after a rejected approval, not a standing state | "task review or destination is stale" `MultiFileLibrary.swift:249`, "result review is stale" `:337`, "Copy approval is stale" `GuardianPlanLibrary.swift:141` | yes |
| Resume a table run | real | "Resume run" `TableView.swift:226,229` | yes (new row) |
| Resume from a chosen stage, queued Harri messages, "Continue on Claude" | absent | | |
