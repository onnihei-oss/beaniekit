# Review: issues found and improved decisions

This is a review of the conversation's ideas, not a code audit. Product requirements are adopted; implementation mechanisms below are proposals to reconcile with the actual repo.

| Issue | Why it matters | Improved decision |
|---|---|---|
| Automatic removal slipped into the cleaner discussion | The original brief forbids automatic deletion of originals | Retain that boundary. Automate approved scan/proposal/archive/verify steps. Exact original-file removal requires explicit confirmation and fresh validation. |
| “Challenges everything” can become performative negativity | Objections are not automatically true or useful | Scrutinize material claims; allow “no material objection.” Separate preference, fact, feasibility, and risk. Evaluate false objections as well as missed errors. |
| Famous advisors create authority theater | A generated opinion is not that person's judgment | Functional roles first, optional method-inspired references second. No endorsement, claimed identity, fabricated quotes, or personality vote as evidence. |
| Too many agents inflate latency and quota use | A roster is not a reason to run every role | Select a small relevant team; publish actual calls and limits. Quick can use two proposals, critique, synthesis within an existing four-turn cap if the current runner supports it. |
| Multiple agents may share correlated errors | Separate roles do not guarantee independent knowledge | Independent first drafts, explicit shared-model disclosure, source/tool checks, human decisions. Preserve unresolved disagreement instead of majority-vote truth. |
| A Butler language model could hallucinate menus and completion | Generic app descriptions are insufficient | Versioned feature/action/help registry plus observed UI/job state. Generated language never creates task completion, artifact existence, or permissions. |
| “Show me” could turn into brittle screen clicking | Layout, localization, and window sizes change | Use registered semantic routes and control anchors within BeanieKit. Missing or disabled controls produce explanations. No global screen-control permission for ordinary in-app help. |
| Butler installation could become a heavy prerequisite | Creative apps share the machine | Useful deterministic notifications, search and guides before any model. Opt-in local adapter, short context, measured resource policy, no hidden cloud fallback. |
| Prior exact model suggestion was over-specific | No benchmark or installed-runtime evidence exists here | Treat the earlier Qwen3.5 4B suggestion as unverified. Select compatible local candidates at implementation time; record version, license, artifact size and hardware results. |
| A “smart app” could become an always-running agent swarm | Resource use and surprises would undermine daily work | Event-driven workflows, explicit budgets and scope, one local inference at first, priority for recording/playtesting, visible queue and pause controls. |
| Retrying a job can duplicate side effects | Crashes, timeouts and uncertain CLI outcomes happen | Durable operation IDs, deduplication and outcome reconciliation. Unknown outcome is not success; don't blindly retry irreversible effects. |
| Copying to a server was treated as sufficient proof | Wrong destination, stale source, retention, or failed recovery can invalidate it | Bind archive to source/version/destination identities, verify remote bytes, exercise restore, retain a recovery manifest, and revalidate before removal. |
| Trash was equated with reclaimed space | A local Trash operation does not immediately free storage [S04] | Show selected logical bytes, Trash bytes and observed free-space change separately. Do not silently empty global Trash. |
| “Project-aware” could overpromise dependency detection | An app cannot infer all external references | Protect explicit roots and known references. Unknown usage remains unknown; no claim that a file is unused based on absence from a partial index. |
| Workshop self-improvement could damage its own recovery path | Source tests don't prove install/data rollback | Separate candidate workspace, app identity/data profile as appropriate, approved updater, consistent state snapshots and migration/recovery tests. Keep repair entry points independent of the AI. |
| A worktree was implicitly a sandbox or backup | Linked Git worktrees share repository state [S05] | Use worktrees for organization only. Preserve dirty/untracked work separately and enforce process/output permissions independently. |
| Retro style could reduce readability and accessibility | Pixel headings and illustrations do not justify tiny text | Hybrid typography, native controls/semantics, visible focus, scalable layout, reduced-motion/static modes and contrast checks. |
| Concept art was called a tiny sprite | Both supplied robot PNGs are large high-color concepts | Preserve them as reference; produce a coherent low-resolution production sheet later. Do not pretend current files are uniform-grid 16-color sprites. |
| Multiple tabs could duplicate sessions and data | Projects, Agent Studio and studios overlap | One project/session/artifact model with specialized views. Toolbox owns integration capability; Workshop consumes diagnostics; Butler exposes actions. |
| Persistent memory could solidify bad suggestions | Generated summaries are not accepted decisions | Provenance and states: proposed/accepted/superseded/needs-rechecking. User acceptance is explicit; scope preferences by project. |
| “Background work” could imply activity while the app is quit | A menu bar or scheduled worker is a separate capability | Show worker availability. Do not promise work while quit unless an explicitly enabled background component has been implemented and verified. |
| Attractive previews could be mistaken for implementation | The earlier conversation includes illustrative UI language | Only the supplied screenshot is evidence of visible controls. Proposed UI and fixture records are not proof of functioning integrations. |
| The new brief could reset ongoing development | The user already has an active work-chat builder | Deliver this as a mergeable addendum; preserve latest state and skip completed work. |

## Authority and scope resolution
Explicit newer owner decisions take precedence over older product-direction suggestions. Observed code determines current implementation status. This addendum does not itself grant new filesystem, network, cost, install, deployment or destructive authority. Conflicts affecting those boundaries must be surfaced; keep the safer existing behavior while continuing unrelated authorized work.

The original baseline's no-auto-delete restriction is not silently superseded by enthusiasm for automation. The product still aims to make real space available, with a practical, reviewable removal step instead of disabling the cleaner altogether.

## Product improvements introduced by the review
- A shared action registry also powers menus, keyboard commands, Butler guidance and tests: one meaning of an action across interfaces.
- A separate review state prevents “job done” from meaning “accepted.”
- A capability evidence ledger makes unavailable features and integration failures explainable.
- A provenance-aware output shelf and review inbox replace hunting through chat history.
- A dry-run view explains every automation trigger, condition and planned effect before it is enabled.
- A deterministic recovery mode remains usable if the model, a plugin, or an app update fails.
- Implementation proceeds in useful end-to-end slices rather than a large platform rewrite.

Source IDs refer to `../references/SOURCES_AND_PROVENANCE.md`.
