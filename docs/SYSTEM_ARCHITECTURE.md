# System architecture & implementation boundaries

## Pragmatic target architecture

```text
Native SwiftUI macOS host (UI + user approvals + security scoped folders)
   ├─ Projects & project memory (SQLite, export Markdown/JSON)
   ├─ Roundtable / Idea Board (streamed proposal, review, debate events)
   ├─ Agent Studio (session view, permissions, diffs, task queue)
   ├─ Web Studio (site project, browser runs, comparison artifacts)
   ├─ Toolbox (CLI/plugin/MCP/local-model diagnostics)
   └─ Guardian (disk map, policy previews, receipt and restore evidence)
             │
             ▼
Local orchestration service (start with Python stdlib CLI -> IPC/event protocol)
   ├─ Claude Code adapter (installed/authenticated CLI, later supported SDK)
   ├─ Codex adapter (installed/authenticated CLI, later App Server)
   ├─ Ollama adapter (loopback only, optional)
   ├─ Provider-neutral council coordinator (budget/cancel/status/events)
   ├─ Tool integrations (selected MCPs / external CLIs / test recipes)
   └─ Guardian engine (strict deterministic policy, NOT LLM-controlled)
             │
             ▼
Local SQLite + artifact folders + external owner-approved data roots
        │
        ├─ Git worktrees, test captures, source code (scoped access)
        └─ backup server: Restic versioned backups + Rclone media archive
```

## Current state vs target

**Current v0.3 source:** single-file SwiftUI GUI, subprocess bridge to Python; independent CLI Roundtable; CLI Guardian; Toolbox audit; Web source inventory. No durable DB, streaming, auth integration, bundled Mac app, or real backup server configuration. Keep working code and tests, but refactor into modules incrementally.

**Target:** SwiftUI views bind to typed observable view models and injected service interfaces, not raw shell output strings. Long-running tasks stream structured events, support cancellation and surface errors and budgets. The storage policy engine runs deterministic rules separate from all model prompts. SwiftUI may remain the app host while tested Python CLIs continue to implement domain logic during migration.

## Separation of concerns

- **Presentation:** app navigation, idea board, progress, diff viewer, approvals and settings. Never parse user file paths out of LLM replies for action.
- **Application services:** project/session lifecycle, command submission and approval enforcement; owns state machine.
- **Agent adapters:** implement `isAvailable`, `start`, `events`, `cancel`, `usage` and `capabilities`. All external versions/capabilities are detected on Mac, not assumed.
- **Tool registry:** availability, provenance, requested permissions, project allowlist, health and troubleshooting; distinct from plugin installation.
- **Guardian engine:** local files only within owner-selected allowlisted roots, no implicit symlink traversal; immutable preview plan, revalidation at action time, auditable receipts.
- **Persistence:** SQLite for records, Markdown/JSON for portability. Store artifacts outside source repo, keep secrets in Keychain when future auth requires them.

## Suggested core data entities

- `Project`: id, name, kind, repo paths, selected resources, skill/tool allowlist, approved instructions, created/updated.
- `ProjectFact`: statement, type=`confirmed_decision|assumption|hypothesis|source`, provenance, owner approval, timestamps.
- `CouncilSession`: objective, mode, role roster, provider/model, cost budget, status, input access scope, output folder.
- `AgentTurn`: role, provider, promptHash, result, model, usage, errors, start/end, evidence links.
- `Proposal`: id, sessionId, rationale, benefits, risks, estimated effort, assumptions, alternatives.
- `Challenge`: proposalId, reviewerId, criticism, claimed evidence, response; does **not** erase original proposal.
- `Decision`: id, projectId, accepted/modified/rejected alternatives, approvedByUserAt, rationale.
- `Task`: dependency, acceptance tests, skills/tools allowed, worktree, status, review report.
- `ToolIntegration`: kind, source, version, installation/check state, capability, project scope and permissions.
- `StorageCandidate`: stable local file identity, metadata, source rule, intended action, verification state.
- `ArchiveReceipt`: source digest/size/mtime, destination, remote digest, restore evidence, createdAt, eligibleAfter, approvals.
- `AuditEvent`: actor, action, target, precondition, result, timestamp, reversible/irreversible indicator.

Create schema migrations, not direct ad hoc dict expansion. Version persisted payloads. Never store auth tokens in plain session exports.

## Session state machine

`draft → awaiting_permission → independent_generation → cross_review → revised_options → synthesis → awaiting_owner_decision → approved_plan → execution → verified → archived`.

States `canceled`, `partial`, `failed` must be representable from every active phase; no silent fallback to success. If fewer than two distinct proposals succeed, mark the session incomplete rather than inventing agreement. Do not let a research model cite another model's unsupported claim as independent evidence.

## Trust and security boundaries

1. **LLM:** can propose actions. Has no capability to delete, authorize or mutate config except through deterministic host permission gates. Prompt injection in repo/web/MCP content is considered hostile.
2. **Cloud providers:** may receive explicitly scoped source/brief text. Display provider and content scope before sending confidential files.
3. **Subprocesses:** call signed/known binaries from allowlisted paths where practical, constrained cwd, bounded concurrency/timeouts, stdout/stderr limits and cancellation. `claude -p`/`codex exec` no-tools flags alone are NOT a hardened OS sandbox.
4. **Mac filesystem:** packaged sandboxed apps should use user-selected folders with security scoped bookmarks. CLI dev mode should not be mistaken for App Sandbox permission testing.
5. **Backup server:** remote copy cannot be treated as an available backup until fresh checksum and test restore; never use `rclone sync` destructive deletion by default.
6. **Plugins/MCP:** source verification, vulnerability/risk review, capability and network scope, hook audit and per-project enablement.

## Integration stages

**Stage A:** keep CLI adapters stable, confirm actual flags and authenticated behavior on Mac, add event file and session persistence.
**Stage B:** evaluate official Codex App Server and Claude agent SDK or supported Claude Code plugin/runtime integration. Choose based on actual authentication/entitlements, costs, permissions and host control; preserve CLI fallback.
**Stage C:** scoped MCP, Godot/Blender/REAPER workflows and local Ollama/MLX with objective benchmarks.

## Native implementation guidance

- macOS 14+ for development; Xcode version compatibility verified on Mac.
- Split oversized `BeanieKitApp.swift` after establishing clean build: `App/`, `Features/Roundtable`, `Features/Projects`, `Features/Toolbox`, `Features/Guardian`, `Services/`, `Models/`, `Persistence/`.
- Avoid combining SwiftUI state and blocking `Process` reads. Use async commands, cancellation and structured output, but don't break working CLI contracts.
- Use `AppStorage` only for harmless UI preferences and references, not credentials.
- Menu bar utility/launch agent arrives only after file access and lifecycle tests.

## Implemented Sprint 0 slice

`Sources/BeanieKitCore` now owns `ScriptRunner`, typed `ProcessRequest`/`ScriptResult`, fixed `PreviewCommand` construction, repo validation/discovery, `TeamPreview` decoding and repo-local settings. SwiftUI `ScriptJob` owns one cancellable job with a revision token; input changes invalidate old output. `scripts/process_host.py` preserves/creates a child process group before executing a preview CLI. The native runner caps retained output, drains pipes, closes stdin, enforces deadlines, kills tracked descendants and reports nonzero exits distinctly. It is a lifecycle boundary, not an OS security sandbox.

No persistent service, SQLite, live provider events or cost ledger has been introduced. GUI commands cannot request `--run`/`--apply`; live provider and storage mutation CLI gates also fail closed in this milestone. User-selected repo contents remain trusted executable code and require source review before running.


## Implemented local draft storage (v1.2)

`RoundtableSession` is a typed Codable v1 document. `RoundtableStore` is an actor using the macOS system SQLite library through a tiny `CSQLite` module. Each operation opens/closes a connection outside the main actor; SQLite has a two-second busy timeout. `PRAGMA user_version=1` records the schema; initial table creation/version assignment is transactional. Unknown nonempty version-zero databases, future versions, unreadable payloads and mismatched identity/revision fail visibly without reset or deletion. Updates match the previous revision in an immediate transaction, so a stale window must reopen or save as a new session. The encoded payload is limited to 2,000,000 bytes on both write and read, with smaller per-field UTF-8 limits.

`RoundtableLibrary` owns UI draft state and asynchronous save/load/list operations. Busy operations block edits; failed saves retain the draft. The app retains one library per workspace for its lifetime. Sessions contain only local drafts, manually entered notes and optional offline roster JSON; there is no execution approval state to reload. Changing the question, mode or objective invalidates the preview. Late previews must match the submitted session ID and inputs. All roster availability/authentication claims remain snapshots and unverified.

New storage directories use 0700 and a new database 0600; existing file permissions are not rewritten. Redirected directories, symlink/hardlink database files and redirected SQLite sidecars are rejected. SQLite NOFOLLOW uses the POSIX canonical path because Foundation abbreviates `/private/var` to `/var` on macOS. These checks protect normal local use; they are not an App Sandbox boundary against another malicious process replacing directories concurrently. App Sandbox/security-scoped bookmark, encryption, cloud sync, backup/export and revision history are not included. Source packaging excludes the entire local-data tree.


## Live subscription pilot — v1.3

`LiveRoundtable.swift` defines immutable ephemeral approval, bounded limits and typed per-turn results. `RoundtableLibrary` saves before review, consumes the matching approval synchronously before starting, invalidates it on edits, locks session changes during execution, and autosaves terminal results. `LiveRoundtableView.swift` presents paths/limits, the exact question and roles, cancellation, completed-turn progress and saved replies. App termination cancels active runs and waits for their persistence; a failed save blocks that quit request.

`SubscriptionLiveService` creates private workspace-local request/checkpoint directories and invokes `roundtable/live_service.py` in an isolated process group. The helper checks the reviewed SHA-256 and atomically claims it once. It preflights both subscription logins, runs four fixed sequential roles and stops on failure, cancellation, timeout, token/call stopping or unknown usage. Initial proposals are isolated; later prompts contain earlier successful replies as untrusted text. No project files or user notes enter the prompt.

Children get an environment allowlist with API credential/routing/plugin variables removed. Claude runs with safe/restricted settings, no tools/MCPs or session persistence. Codex uses ChatGPT-only auth, ignored user configuration/rules, ephemeral read-only execution and disabled tools/apps/plugins/host skills. A macOS per-process profile blocks writes to global Claude/Codex configuration, authentication and instruction files, including resolved paths. Codex's mandatory `~/.codex/tmp` launcher runtime and existing installation-id file are exceptions; the installation-id content was checked unchanged. Models-cache writes remain blocked and can emit a harmless diagnostic. This is not a full network/filesystem confinement policy for arbitrary untrusted provider binaries.

Separate stdout/stderr and nonblocking stdin avoid deadlocks; stdout is capped at 1 MiB, stderr at 16 KiB, each saved reply at 40 KiB and compiled prompts at 60 KiB. Private bounded diagnostics may retain provider text after a failure; `local-data` is never source-packaged. Calls mean CLI turns, not internal HTTP attempts. The app retries nothing, while provider transport behavior is bounded by the turn timeout. Token thresholds are checked after a turn and can overshoot; unknown usage stops the next turn.

SQLite schema/payload v2 store up to ten terminal runs per session, with migration from v1. Approval and credentials are excluded. A preapproval encoded-size guard reserves space beneath the 2 MB payload limit. Completed/partial results reopen without approval. Progress uses polled checkpoints; token streaming, crash-time checkpoint recovery UI, export and cross-session accounting are future work. Actual runtime and UI acceptance are documented separately in `qa/LIVE_ROUNDTABLE_REPORT.md`.


## Native UI acceptance harness — v1.3.1

`scripts/test-native-ui.sh` creates a private temporary workspace and generates a small local Xcode UI-test project. Xcode packages the already-built production binary into a distinct local test bundle. The workspace gets fixture sessions through the production SQLite store. UI tests assert false-only paths in both fields and the immutable review; a fixture-only helper guard rejects every other executable before execution. A guarded pre-authentication pause exercises Cancel and normal Quit. Production approval/provider logic has no test-mode switch. Screenshots use the test app's window, avoiding unrelated desktop contents. The external desktop automation service remains separate from this verified Xcode path.


## Decision capture and reviewed Markdown — v1.4

`RoundtableDecision` is an immutable owner-confirmed planning record, distinct from every model reply and execution approval. It stores choice, rationale, dissent/open questions, next steps, timestamp, original question and optional run ID. Up to twenty records fit within the existing 2 MB document bound. `RoundtableLibrary.confirmDecision` checks the exact reviewed draft, clears a pending run ticket and atomically saves a copy with the new record. Only a successful store write updates the UI draft/baseline. Revision conflicts retain both the original draft and unconfirmed form. Running/busy state prevents confirmation. No decision is sent in live prompts.

Schema and payload v3 preserve v1/v2 data. The table is unchanged; schema version bumps transactionally on open. Older apps' version checks reject v3, preventing silent decision loss. Optional decisions decode absent from old payloads; duplicate IDs, invalid run references, oversized fields and future versions reject visibly.

`RoundtableMarkdown.render` is a pure deterministic renderer of a frozen snapshot and explicit inclusion choices. It exports title/question, confirmed decisions and run status/usage, with notes off by default and replies on. Text fields use a fence longer than any embedded backtick run. It never serializes raw requests, diagnostics, executable paths or runtime files. Model claims are labelled unverified, and next steps remain planning. `RoundtableDecisionView.swift` provides confirmation, saved-record display and exact preview. `NSSavePanel` chooses a local file; only Save writes the captured reviewed UTF-8 string atomically. Cancelling either sheet writes no export. Export does not save the session or produce/reuse approval.


## Read-only saved proposal comparison — v1.5

`RoundtableLibrary.comparisonSnapshot` clears a pending live ticket and loads the persisted session through the existing store without saving or replacing the UI draft/baseline. Busy/live state rejects the operation. New drafts produce an empty run-history snapshot without creating storage. Read failures leave the draft intact and show an error. Unsaved result history cannot be presented as saved.

`SavedProposalComparison` projects only the fixed pilot's first two turns when role and provider match the independent product/engineering contract. It never borrows a critique/brief, another run or another question. Preferred selection is the newest pair of successful nonblank replies, then newest partial text, then newest run. `ProposalComparisonSheet` holds a value-copied snapshot and local selection, with exact original question, provenance, failure/missing states, selectable literal text and independent scrolling columns. It has no provider, file writer, decision confirmation or execution entry point. No schema or persisted comparison preference is added.


## Local AI readiness and trial — v1.6

`LocalAI.swift` adds a narrow `LocalRoute` allowlist, native `LoopbackTransport`, metadata parser, Ollama adapter and transient `LocalAIController`. Allowed routes are GET Ollama tags/ps/status, POST metadata show/chat at literal 127.0.0.1:11434 and GET LM Studio native model list at 127.0.0.1:1234. There is no URL editor, environment host/proxy selection, auth credential, downloader or server launcher. Ephemeral URLSession has proxy/cookie/credential/cache storage disabled, refuses redirects and authentication challenges, limits response bytes incrementally to 1 MB, and uses resource timeouts. Those transport policies were inspected; real redirect/proxy/auth scenarios were not runtime-tested in this slice.

Readiness does not generate or load a model. It separates installed versus loaded metadata, rejects malformed names/duplicates, and marks unsupported policy/loaded status unknown. `LocalTrialPlan` freezes session ID, question, local model/digest, one request and limits. Review checks installed metadata and local-only server policy. Approval is consumed before async work. The adapter checks model identity, local GGUF/completion metadata, remote fields, and positive cloud-disabled status again at the last pre-chat boundary. It posts only fixed instructions/question, with 256 requested output tokens, 2048 context, no tools/thinking/truncation/shift and 30s keep-alive. It rejects incomplete, remote, tool-call or oversized replies and never retries/falls back. These checks trust the local daemon; they are not OS network confinement or an atomic lock against other processes changing its settings.

Controller generation tokens prevent cancelled metadata review from restoring late approval. Cancellation consumes the ticket and cancels the client; it does not prove server compute stopped. New checks, close/reopen and new controllers do not restore approval. `LocalAIView.swift` uses a frozen session question and explicitly labels the trial reply transient/not saved. This separate trial has no SQLite schema/history/decision/export integration and no cloud council runner access. Opening it dismisses any pending cloud ticket; existing cloud approval and process bridge remain unchanged. No global settings are written.

## Reviewed local briefs — v1.7

RoundtableSession's optional localPlanningBrief is owner text (<=2048 UTF-8 bytes), stored in the existing bounded payload under schema/payload v4. Migration changes the DB version without rewriting old rows; later saves promote payloads. All decision/cloud-terminal save paths preserve v4. An explicit library action saves the exact reviewed whole draft with revision conflicts; no consent flag is stored. LocalTrialPlan defaults to no brief even for a session containing one. Explicit inclusion freezes context separately from the exact question; combined bytes <=4096, without truncation. The adapter adds a labelled unverified context message before the question, retains local transport/approval gates and never reads other session data. UI state resets inclusion on reopen and retains the actual reply plan only transiently. Cloud plan serialization and Markdown rendering do not include the field.

## Saved local reply records — v1.8

SavedLocalReply is a Codable immutable planning record, distinct from the non-Codable LocalTrialPlan approval ticket. The controller constructs it only after a successful, noncancelled adapter result. It retains approved question/brief/model metadata and limits, actual reply/cap/usage/elapsed and completion time. No pending approval, runtime transport, credentials or localWeights flag is persisted. RoundtableSession validates at most ten distinct IDs under payload/schema v5, plus the existing encoded 2 MB store bound. Migration advances schema without rewriting v1–v4 payload rows.

saveLocalReply freezes the reviewed whole draft and completed record, verifies originating session, rejects stale revisions/duplicates/overflow, and saves atomically. Error keeps the current draft and temporary record. localReplySnapshot loads persisted records without replacing unsaved edits and clears a cloud ticket; its native sheet has no controller or inference path. Ordinary brief/decision/cloud-terminal/copy saves preserve the local array. Copied sessions retain original record/source IDs. Requests and Markdown do not include local history automatically. Native fixture injection occurs only in copied temporary source with a separate executable; production has no fixture flag or network fallback.

## Configurable team builder and execution — v1.9

AutoTeam.swift holds validated TeamProvider/TeamModel/TeamMember/TeamConfiguration and bounded metadata-only TeamCatalog. Codex candidates come from a no-follow bounded regular cache; concrete documented Claude candidates are unverified; Ollama candidates retain installed digest/size and positive cloud-disabled policy. IDs cannot inject CLI options. Auto round-robins providers and prefers distinct model choices. The Codable configuration contains setup, never approval.

LivePlan optionally freezes a team; legacy plans still use the unchanged fixed service. RoundtableExecutionService routes to TeamRoundtableService for sequential independent proposals, review and brief. The latter wraps each client in a cancellable monotonic deadline and stops later turns on failure, unknown usage, capped local output or token threshold. TeamTurnClient reuses LocalAIAdapter for Ollama and ScriptRunner plus exclusive hash-bound workspace files for cloud. team_turn.py reuses live_service's subscription auth, isolated command/environment, no tools/global writes and one-shot consumption, adding explicit per-process --model. No auto retries/substitutions.

RoundtableLibrary reserves bounded history capacity and saves exact reviewed setup before arming a memory-only ticket. Generation/cancellation guards prevent late preparation after close. Approval is consumed before execute; terminal partial/results save under schema/payload v6. Normal Quit cancels/waits/saves. Progress is memory-only for teams: no guarantee every local turn survives abrupt termination. Legacy rows are preserved; older writers reject the DB version. Team configuration and requested/reported identities survive copies, generic decision links, Markdown and first-two proposal comparison. Standalone local history remains separate.

AutoTeamView owns transient metadata, picker/manual candidate state and exact approval sheet. Opening/saving/rechecking/reopening grants no run permission. Fixture injection is applied only to temporary copied source with exact single-match substitutions, separate binary and fixed catalog/client/local transport; production has no runtime test toggle.

## Local phase instructions — v1.9.2

LocalPlanningPurpose is a transient typed plan field, defaulting to proposal for the separate local trial. TeamTurnClient derives it from the already frozen team phase before passing the compiled prompt to LocalAIAdapter. The adapter uses distinct proposal/critical-review/brief system instructions and explicit never-restored approval policy. It retains exact weight/policy rechecks and fixed route/output/context/no-tool/no-truncation constraints. Purpose is not an approval and is not persisted independently; team history already records phase. TeamApprovalSheet now displays digest/size for every local phase. The native real mixed trial found/verified this correction; source/test evidence and limits are in the mixed report.
