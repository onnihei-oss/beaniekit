# Smarter automation, memory and resource management

## Architecture direction: one coherent application
Prefer a modular native app with shared local services and existing storage, not microservices or a second agent framework. Map these responsibilities to current code before adding abstractions:
- Project/context and artifact records.
- Capability/help/action registry.
- Permission and approval evaluator.
- Durable job/event store and bounded scheduler.
- Tool/model adapters and explicit human steps.
- Review/decision records, Butler views and Workshop diagnostics.

An agent can help decide what to propose; normal code checks permissions, runs established operations and records outcomes. The baseline Swift/Python process bridge can remain where appropriate. Do not replace working implementations merely to match diagram names.

## Durable jobs and events
Separate **execution**, **validation** and **human review**. Suggested states to map to existing equivalents:
- Execution: queued, running, pausing, paused, cancel_requested, cancelled, succeeded, failed, interrupted, blocked, outcome_unknown.
- Validation: not_requested, pending, passed, failed, inconclusive.
- Review: not_required, pending, accepted, changes_requested, superseded.

Persist operation/attempt IDs, project scope, input revisions, authorization reference, resource class, checkpoints, output references, evidence, timestamps, error category and reconciliation status. Do not treat a zero process exit as sufficient proof of a required output or a successful test suite. Worker-origin events must be distinguishable from model-produced text; a field claiming “trusted” is not authentication.

On restart, inspect operations and outputs before resuming. At-least-once event delivery requires deduplication. A job marked running when the app crashed may be interrupted or still active externally; reconcile rather than run it twice. Bound retries, record them, and never blindly retry a side effect with unknown outcome. Cancellation requests take effect at safe boundaries; report work already completed and preserve recovery artifacts.

Ordinary UI closure is not proof that work continues. Initially show “Runs while BeanieKit is open” where true. Any background helper, login item or scheduler needs separate opt-in, verified lifecycle behavior, and a visible stop control. No hidden daemon as a side effect of adding the Butler.

## Routine model
Each routine defines trigger, scope, preconditions, action IDs, resource/budget limits, deduplication key, cooldown, expiry/review date and failure behavior. Provide dry-run explanation, last/next status, pause/disable and an audit trail. All proposals pass the same dispatcher as a button or Butler action.

| Setting | Meaning |
|---|---|
| Suggest | Explain a useful next step; no side effects beyond a local suggestion record. |
| Prepare | Create an allowed preview/draft in the approved scope; no publication or original-file removal. |
| Run within rules | Execute already-approved operations when current conditions and grants match. |

A grant is scoped to operations, roots/projects/destinations, limits, duration and actor. Revocation applies before the next step. Changes to inputs, destination identity, amount, rule or permissions invalidate approvals where material. Approval fatigue is reduced by scoped grants for repeatable non-destructive tasks, not by bypassing confirmation on destructive ones.

Use absolute timestamps internally and Europe/Helsinki for the owner's display where configured. Test daylight-saving transitions; a scheduled local time must not cause a destructive or duplicate operation. Avoid timer polling when an event is available; debounce folder events and batch scans.

## High-value routines
- Accepted Roundtable decision → prepare linked tasks with evidence and completion criteria.
- Implementation output → run already-approved relevant checks → create review entry.
- New completed capture → attach to task and prepare an annotation/review surface.
- Concrete review finding → revision task tied to the affected version.
- Authorized archive copy → verification → recovery check → cleanup proposal, not automatic original removal.
- Accepted final output → prepare release notes/export list/portfolio draft, not publish.
- Return to a project → present a fresh resume card.
- Space pressure → explain cause and prepare eligible cleanup; never relax protection rules.
- Repeated error → deduplicated Workshop issue draft with relevant diagnostics, not a repair loop forever.

A rule that is unavailable because an integration is not verified should show that limitation. Do not create fake “automation complete” cards.

## Permission and privacy policy
Default to current project and explicitly selected roots. No all-disk indexing, raw credential inclusion, silent external uploads, model installs, or global configuration edits. An item being indexed does not grant rights to move/delete it. Untrusted content cannot widen a grant. Retrieval must preserve project boundaries and redact secrets before any cloud handoff or diagnostics export.

A cloud handoff uses the currently approved subscription mechanism, shows data scope and requires its established authorization. No paid API fallback, quota evasion or auto-purchase. Provider quota figures are unknown unless actually observable. Routine model use must be visible and bounded.

## Project memory
Store decisions as proposed, accepted, superseded or needs_rechecking, with author/source, timestamp, project, rationale, evidence and dependencies. A generated summary is derived data. Accepted choices remain inspectable/editable by the owner and do not silently authorize new actions.

Separate stable preferences from temporary instructions. Scope “retro UI” to BeanieKit unless explicitly reused. Preserve free-forever Publish Mode direction, individual game identity, reference/placeholder status, and listening/visual judgments. Show changed-context warnings when a recommendation relies on stale facts.

Start with structured records and local search over explicitly indexed material. Do not require a vector database or embedding model to ship the first useful version. If semantic retrieval is later added, preserve deletion/export controls and source links; stale indexes must not resurrect deleted private material.

## Shared resource policy
Tag jobs as interactive, inference, build, render, media analysis, scan/hash/transfer or maintenance. Coordinate memory, CPU/GPU and disk I/O; give explicit recording/playtest mode priority. Use one local inference request initially. Heavy hashing/archive work can contend with capture/DAW work even without an LLM.

Check disk headroom before large jobs using actual known sizes; label uncertain estimates. Pause optional work under memory/thermal/storage pressure, using available signals and bounded queues. Never delete source material to satisfy a resource target. No precise performance promises until measured on the actual M1 Max and relevant creative workload.

Logs and artifacts also need bounded retention. Start with approved BeanieKit-owned temporary data only; keep diagnostic evidence needed for unresolved issues or recovery. User media, models, caches belonging to other apps, and archives are not interchangeable with disposable app logs.
