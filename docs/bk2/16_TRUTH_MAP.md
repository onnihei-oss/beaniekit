# Truth map: what in the mockups is real

> Verified in stage S1 (2026-11-24): see `TRUTH_MAP.md`, which wins where the two differ. This file is kept as supplied.

Use: before a screen is built, every element is real (stored or live data exists), derived (computed from stored data), or absent (not built, shows nothing). The build agent verifies each row against the code in stage S1 and corrects this file. Rows come from the plan critique; [V] was checked in the repo by the reviewer, [?] must be checked.

## Shell
| Element | Status | Note |
|---|---|---|
| Project picker, breadcrumb | real [V] | existing project scope |
| Stop key | real [V] | existing global Stop commands |
| Model and permission pickers in the bar | absent | Work has its own model and CLI fields on the task |
| Status line: local Ollama state | real [?] | `TableLocalStatus`, `LocalAI` |
| Status line: Claude, Codex, OpenRouter "ok" | derived [?] | CLI found on disk, key stored; never a live call or Keychain read at launch |
| Status line: Codex "31% of 5h", OpenRouter "€0.41 of €9.20" | absent unless stored | show spend only from `TableQuotaStore`/`TableMoney` if present |
| Status line: A backup server | absent | |
| ⌘K "commands" | real as the existing screen finder | label it "find screen" |

## Dashboard
| Element | Status | Note |
|---|---|---|
| Needs you / running / done counters | derived | from `ActivityFeed`; "needs you" only for requests pending in this session or paused runs |
| Queue rows | derived | saved Table runs, Work attempts, checks, mutations |
| Stage progress on a running row | real for Table runs [V], absent for Work | |
| Hour chart | derived | from saved timestamps |
| Provider rows with live usage, Max API credit row | absent | show "no live gauge" or leave the row out |
| "Worth knowing" log | derived | failures and limits that were saved; nothing invented |
| Guardian receipt row | real [?] | only if Guardian saves a receipt record; read-only link |

## Roundtable
| Element | Status | Note |
|---|---|---|
| Stage bar | real [V] | nine engine stages, not the mockup's five |
| Seats with model, role, state, cost | real [V] | Table view models |
| Table screen "1 open claim", round counter | derived [?] | only if the run state exposes it; otherwise the current stage name |
| Packet per debate message | absent | no per-message event |
| Disputed claim panel | real after the edit stage [V] | not during the debate |
| Claims so far (agreed, unsourced, disputed) | real after edit [V] | hidden before |
| Findings, Plan, Prompt, "Send findings to Work" | absent | later pass |
| Budget: calls, spent, cap | real [V] | `TableMoney`, quota store |
| Pause, Stop | real [V] | |
| "Add a note for both" | absent [?] | |

## Work
| Element | Status | Note |
|---|---|---|
| Thread list | real as saved tasks [V] | |
| Chat messages, composer, "Ask Roundtable" | absent | Work is a task flow; the existing decision → task bridge stays where it is |
| Stage bar | derived | task, proposal, candidate, check, apply, review |
| Approval card | real as the existing sheets [V] | the card is a summary row that opens the sheet |
| "Always allow", ⌘↵ approve | absent | |
| Diff | real [V] | original and candidate comparison |
| Terminal | absent | check evidence is shown as saved records |
| Worktree, tests status | absent / real | no worktrees; saved check summaries are real |

## Bad-day states
| State | Status |
|---|---|
| Empty Work, offline, provider not found | real |
| Seat failed, run stopped | real for Table [V] |
| Approval expired | real as "stale" in the existing flow [?] |
| Resume from stage, queued Harri messages, "Continue on Claude" | absent |
