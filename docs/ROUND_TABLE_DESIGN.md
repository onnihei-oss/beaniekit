# The Roundtable — multi-agent brainstorming, research and planning

## Primary product idea

A **team of independent thinkers** that helps the owner find options they would not have thought of, not six models adopting roleplay personas to agree with each other. The owner can interject, branch, compare and approve before any implementation is undertaken.

## Team shapes

| Mode | Standard members | Best for |
|---|---|---|
| Quick Spark | Creative, Technical, Producer + one skeptic + synthesizer | everyday ideation |
| War Room | 5 independent specialist roles + 2 separate critics + synthesizer | product, architecture, grant or engineering decisions |
| Game Studio | systems designer, art director, game audio, technical architect, production skeptic | A game prototype / a private project |
| Audio Lab | DSP specialist, ML researcher, dataset scientist, testing engineer, product engineer | Publish Mode detection and audio algorithms |
| Web Council | brand strategist, visual director, frontend architect, accessibility critic, content/SEO | websites |
| Product Studio | founder/product strategist, competitor researcher, implementation engineer, buyer skeptic, business analyst | realistically profitable product concepts |

Roles are configured with provider, model, focus and eligible skills. `configs/team.json` and `configs/web_team.json` are already runnable previews. Additional role configs may be added as a focused implementation task.

## Suggested interaction

1. Intake: natural-language brief, project, success criteria, priority (creativity vs proof vs speed), budget, deadline, explicit authorized resources. No mandatory multi-field form.
2. Independent generation: multiple *separate* model calls, hidden from each other until all arrive. Their outputs remain visible after the round.
3. Fact check: permitted research citations and distinction between directly verified facts vs plausible ideas; a model output isn't a verified source.
4. Challenge/debate: reviewers disprove assumptions, identify opportunities and disagreements. Optionally one rebuttal round, fixed budget and stop criteria.
5. Side-by-side presentation: concise idea cards, highlights, limitations, alternatives, change-your-mind evidence.
6. Owner intervention: ask a role directly, combine elements, fork an idea or request a targeted research test. Explicit decisions are saved.
7. Final plan: up to three options, a strong recommendation, preserved dissent, milestone tasks, dependencies, checkable tests, cost/time risks and unknowns. User approval is separate from production execution.

## Data quality rules

- Do not copy all private source files into every provider call. Send curated, user-approved context.
- A peer agent cannot certify another peer agent's unsupported factual claim.
- Confidence must be calibrated: verified by source, tested by tool, expert inference, speculation, or unresolved.
- Never fabricate real market research or citations. Record when internet/browser verification was unavailable.
- A failed provider contributes an error, not a fake anonymous role reply.
- Track run count and tokens/cost if provider exposes reliable accounting; show unknown instead of invented cost totals.
- OpenAI/Anthropic models should not be assumed interchangeable in API shape or pricing. Keep provider-specific adapters.

## Desired UI components

- Top bar: objective + chosen project + mode + budget + provider readiness.
- Agent cards: role, provider, independent/deliberating/reviewing status, output preview, errors and request to focus.
- Idea canvas: pin, group, branch, score with criteria, compare two alternatives, approval decision.
- Challenge lane: contention notes and how each proposal responded.
- Evidence drawer: URLs/files, verified/unverified badges, permission and source timestamps.
- Plans drawer: proposed architecture, tasks, owners, tests and Git issue/export actions (nothing written until approved).
- Session history: resumable local SQLite with full export.

## Implementation strategy

CLI stage exists in `roundtable/team_runner.py`. Stabilize CLI provider compatibility on Mac first, then add **structured JSON/JSONL events** and durable SQLite storage. The SwiftUI interface should show progress as real sessions run. Next evaluate Codex App Server and Claude Agent SDK/CLI integration with up-to-date official documentation; don't silently switch to billing mode or issue API keys. Use one deterministic coordinator so that cross-provider sessions share the same concepts but not uncontrolled shell access.

## Test scenarios

1. Run two role prompts with fake provider fixtures; proposals differ and do not see each other in first round.
2. One provider errors; UI shows partial/incomplete with accurate source.
3. Critics challenge proposals and do not uncritically synthesize group consensus.
4. User rejects top option, saves a dissenting proposal; history preserves actual decision.
5. Session canceled at mid-run; orphan processes cleaned up and state saved.
6. Cost cap and timeout are enforced as far as chosen provider exposes them; unsupported hard enforcement is plainly labelled.
7. A current-market claim with no external source is marked unverified.
8. AI cannot invoke a destructive Guardian action or edit tool permission policy through its text.


## Implemented decision/export slice — v1.4

Native capture manually records the owner's choice, rationale, dissent/open questions and planning next steps. The exact session and new decision save only after explicit confirmation; a run link preserves its original question. Immutable records survive reopening and copies, with revisions recorded as additional decisions. Export previews an exact Markdown snapshot, excludes notes by default and offers saved-reply inclusion. Both are local actions and grant no model/task/project permission. No automatic synthesis extraction, task execution, visual comparison or source verification is claimed. See `qa/DECISIONS_EXPORT_REPORT.md`.


## Implemented saved comparison — v1.5

A saved-run picker and two independent scrolling columns show the pilot's original product/engineering proposals. The selected run's question, provider, model, state and reported usage remain visible; failed/missing replies cannot become fabricated proposals. Viewing and closing is read-only. A choice still requires the separate owner-confirmed decision form. Comparison ranking, generated summaries, branching, cross-run comparisons and research verification are not part of this slice. Evidence: `qa/PROPOSAL_COMPARISON_REPORT.md`.

## Implemented Auto / Customize team — v1.9

Build your Roundtable… offers 2–4 participants from selected providers or exact per-participant models/focuses. One provider can contribute several concrete models. Repeated model choices are labelled honestly. The reviewer and summarizer are chosen participants, adding two calls. Their later prompts explicitly preserve dissent and distinguish unverified claims. First-round calls share no proposals; review and brief receive current-run peer replies, including across providers only after the exact sharing review is approved.

Team setup and terminal history save under v6; opening restores no readiness/permission. Saved team comparison shows the first two participants with frozen focuses and separate requested/reported identity. Full history and Markdown retain all turns. Catalog presence is not account entitlement; no current multi-model quality/access claim. Streaming, mid-run steering, branching, grounded research, hosted additional providers and robust abrupt-crash recovery remain future work. See `qa/AUTO_TEAM_REPORT.md`.
