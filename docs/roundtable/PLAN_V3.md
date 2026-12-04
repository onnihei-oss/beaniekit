# BeanieKit Roundtable — Final Plan v3

Nov 22, 2026 · @the owner

This is the build spec for Roundtable v2. It replaces the earlier review doc, which is kept for history. Nothing has been built yet; this waits for your sign-off.

## Decisions at a glance

Roundtable v2 upgrades BeanieKit's existing team pipeline. Different model families draft separately, review each other's drafts without seeing who wrote them, and an editor from another family builds one document; a debate round runs only when there is a real disagreement. Each row's evidence rating says how much a decision should be trusted before your own benchmark confirms it.

| Area | Decision | Why | Evidence |
| --- | --- | --- | --- |
| Protocol | Drafts, cross-review, gate, edit, audit. No open-ended debate | Voting and selection explain most multi-agent gains; debate alone adds little | Strong |
| Combining drafts | Plan, Review, Decide, Research: best draft as spine plus grafted improvements. Brainstorm: merge all idea lists | Fusion beats picking on open-ended text; picking is safer for decisions. Spine + graft sits between the two | Mixed, benchmark both |
| Editor | Always a different family from the spine's author | Models favour their own text even when names are hidden | Strong |
| Agreement | Drafts agreeing never counts as verified. Unsourced central claims all drafts share go to the evidence check or are labelled "agreed, unverified" | Strong models share mistakes: when two are both wrong, they give the same wrong answer 60% of the time | Strong |
| Diversity | One seat per model family, plus different methods or perspectives per seat | Families reduce shared blind spots; perspective sampling widens brainstorming | Moderate |
| Models | Claude Max and ChatGPT Plus for the strongest seats; OpenRouter for Gemini 4, Kimi K3.1 Pro, Qwen4 Max, DeepSeek V4.1 Flash, Muse Ember; Ollama for private work | Subscriptions already cover the top four models; OpenRouter adds other families cheaply | Moderate: public index, your benchmark decides |
| Fable 5.2 | Editor in Deep | Included in Max up to 50% of the weekly limit; strongest model available | Verified |
| Tiers | Fast, Balanced, Deep, Private in the first release. Extra Deep later | Fewer moving parts until there is data | Judgment |
| Auto | Picks a tier at the start from mode, project and stakes. No climbing mid-run until the benchmark shows it works | Disagreement between cheap drafts is a weak escalation signal | Moderate |
| Running out | Pause and ask in the first release. Pre-approved understudies later | Simple and fits the app's no-substitution rule | Judgment |
| Money | OpenRouter key capped at $10 a month; per-run caps; preflight shows dollars and subscription messages | Your answer; subscription quota is the real limit | Your decision |
| Privacy | OpenRouter account set to no-training providers; private projects stay local; small warning badge on China-hosted models | Your answer; providers' public data policies checked | Your decision |
| Learning | Cut seats or stages only after a cached-draft test and a live trial with controls, approved by you | Small samples can only catch big regressions, so the live trial carries the weight | Statistics checked |
| Proof | Roundtable must beat one strong model, self-refine, best-of-3 and one model with three lenses, or it shrinks | The table has to earn its cost | Required |

**Build:** Claude Code builds M0 to M4 in one unattended pass on a separate branch. Opus leads, Haiku and Sonnet subagents do the routine work, Fable reviews at the milestone gates, and Codex gives a second opinion. Everything is decided and every permission granted before it starts (see Building it).

## What exists today

Audited read-only on 22 Nov in `~/Code/BeanieKit`. The Roundtable Python tests pass. Swift and native UI tests still need a baseline run on the Mac.

| Area | Current state | Where |
| --- | --- | --- |
| Architecture | SwiftUI app, `BeanieKitCore` Swift library, small Python wrappers. Orchestration is in Swift; Python runs one sandboxed model call at a time | `Package.swift`, `Sources/BeanieKitCore/` |
| Team Roundtable | 2 to 4 seats from Codex, Claude and local Ollama. Independent proposals, optional peer replies, critique, decision brief | `AutoTeam.swift`, `TeamExecution.swift`, `roundtable/team_turn.py` |
| Safety | One-use approval tied to a SHA-256 of the request; `sandbox-exec` profile; Claude with `--safe-mode --restricted --setting-sources ""` and no tools; auth checked every turn | `roundtable/live_service.py` |
| Failure policy | A failed turn stops the run. Failures are classified (`quotaOrBilling`, `accessRejected`, `timedOut` and more) | `team_turn.py` |
| Model rules | Only `gpt-*` (Codex) and `claude-opus/sonnet/haiku-*` accepted | `TeamModel.validate()` in `AutoTeam.swift` |
| Answer limits | Team prompts ask for under 90 words; the pilot asks for 220 | `AutoTeam.swift`, `live_service.py` |
| Local models | Ollama only when it reports cloud disabled; context 2,048 tokens; local prompt capped at 4 KB | `LocalAI.swift` |
| Storage | SQLite per workspace, schema v7, JSON payload per session; decisions, follow-ups and Work tasks in the same store | `RoundtableStore.swift` |
| Not touched by this plan | Storage Guardian, Butler, Workshop, job-search and game tooling | `guardian/`, `Butler*.swift`, `WorkshopNavigator.swift` |

Four things in today's code limit quality and must change. Answers of 90 words are too short to carry alternatives and risks. Local models get too little context to be useful. `validate()` blocks OpenRouter and Fable. And the only reaction to a failed seat is to stop the run.

Open before any build work: Git baseline commit, a Swift and native test baseline, and where your earlier saved sessions are (this copy shows zero).

## How a run works

A Balanced run makes about 7 to 9 model calls. Debate happens only when the drafts disagree on something central, and agreement sends shared unsourced claims to a check instead of straight into the document.

[embedded content: Roundtable v3 protocol · 8 stages, 1 gate]

Preflight (cost, quota and privacy checks) runs before the charter and is left out of the picture.

### Stage rules

| Stage | Who | Rule |
| --- | --- | --- |
| Charter | Code; a utility model only for long briefs | Goal, constraints, rubric, and the central topics the answer must settle |
| Drafts | One seat per family, in parallel | Structured JSON: answer, claims (each marked central or not, with sources if any), alternatives, risks, open questions. 600 to 1,200 words of content |
| Cross-review | Each seat reviews the other drafts, never its own; labels A/B/C in shuffled order | Ranking plus objections per claim (factual, feasibility, safety, tradeoff, preference). Borda count across reviewers. Reviewers flag padding |
| Gate | Code | Opens if the top two drafts disagree on a central claim, a high-severity objection is unanswered, or a minority claim has a source the others lack |
| Challenge | Gavel holder and the challenged claim's author | Contested claims only. Concede, rebut with evidence, or leave as dissent. Balanced 1 round, Deep up to 2 |
| Evidence check | Code fetches cited URLs and matches quotes; one web-enabled call for unsourced shared central claims (Research mode, or when web is on) | Without web, those claims are labelled "agreed, unverified" |
| Edit | Strongest seat from a family other than the spine's author | Spine + graft (most modes) or fuse (Brainstorm). Inserts keep source tags; grafted items in shuffled order; unresolved contradictions become margin notes |
| Audit | A family other than the editor's | Checks the result against the charter, contradictions, unsupported claims, constraint breaks. One fix pass at most. Never skipped because drafts agreed |

A claim is **central** if a drafter marks it central against the charter's topics, or a reviewer raises a high-severity objection to it. If no claim is marked central, the gate uses the drafts' main answers.

### Per mode

| Mode | Drafts aim for | Combining | Output |
| --- | --- | --- | --- |
| Plan | 2 or 3 genuinely different approaches | Spine + graft | Recommendation, milestones, tests, risks |
| Review | Independent rubric-based critique | Spine + graft; objections merged | Findings by severity with fixes |
| Brainstorm | Wide range; perspective sampling on | Fuse: merged, deduplicated idea list that keeps its range | 5 to 10 ideas, shortlist, one pick with reasons |
| Research | Sourced claims; one drafter without the shared evidence pack | Spine + graft | Findings, sources, contradictions, gaps |
| Decide | Independent comparison against stated criteria | Spine + graft | Decision matrix, choice, what would change it |

### Two-seat tables

Fast and Private have two drafters, so ranking means nothing. Both cross-review, and a fixed editor (Sonnet in Fast, the stronger local model in Private) picks the spine and grafts.

## Seats and models

Three cloud routes and one local route. Every seat has a cost class (subscription, OpenRouter, local) and a family, and a table never seats two models from the same family unless you insist.

### Routes

| Route | Models | Limit that matters | How usage is reported |
| --- | --- | --- | --- |
| Claude Code CLI on Max 5x | Fable 5.2, Opus 5.5, Sonnet 5.5, Haiku 5.5 | Max 5x weekly limit; Fable capped at 50% of it | Result JSON with tokens and errors |
| Codex CLI on Plus | GPT-6.2 Astra (6 to 50 messages per 5 h), GPT-6.2 Sol (17 to 180), GPT-6.1 Terra (35 to 285), GPT-6 Luna (350 to 3,000) | 5-hour windows plus a weekly limit | Turn usage events |
| OpenRouter | Gemini 4 Carbon and Hydrogen, Kimi K3.1 Pro, Qwen4 Max, DeepSeek V4.1 Flash, Muse Ember | $10 a month key cap | `usage.cost` on every reply |
| Ollama | Qwen3.5 35B, Gemma 4 26B, Qwen3.5 9B | Memory: one large model at a time | Token counts |

### Tiers

| Tier | Drafters | Review | Editor | Audit | Challenge | OpenRouter cost |
| --- | --- | --- | --- | --- | --- | --- |
| Fast | GPT-6.2 Sol (low effort) + DeepSeek V4.1 Flash | Each reviews the other | Claude Sonnet 5.5 | Code checks only | None | About $0.002 |
| Balanced | Claude Opus 5.5 + GPT-6.2 Sol + Kimi K3.1 Pro (game, 3D, business) or Qwen4 Max (images, video) | Each reviews the others, Borda ranking | Strongest seat from a family other than the spine's author | Gemini 4 Hydrogen | 1 round if the gate opens | About $0.10 to $0.20 |
| Deep | Opus 5.5 (high) + GPT-6.2 Astra + Gemini 4 Carbon + Kimi K3.1 Pro | As Balanced | Fable 5.2 (or GPT-6.2 Astra if a Claude draft is the spine) | A family other than the editor's | Up to 2 rounds | About $0.35 to $0.80 |
| Private | Qwen3.5 35B + Gemma 4 26B, local | Each reviews the other | Qwen3.5 35B | None | None | None; nothing leaves the Mac |

Utility work (grouping claims, removing duplicates, format checks) uses GPT-6 Luna through Codex, local Qwen3.5 9B in Private, and Muse Ember on OpenRouter as a fallback. Private is the one tier where local models review and edit; everywhere else they don't vote.

Costs assume medium reasoning on drafts, low on reviews and high on the editor, using the no-training provider prices below. They are estimates until the first runs report real numbers.

### Auto

Auto picks a tier before the run starts and doesn't climb mid-run. Rules: a private project chip means Private. Brainstorm means Fast. Plan, Review, Decide and Research mean Balanced. If you tick "high stakes" (hard to undo, costly if wrong), it uses Deep. Climbing mid-run on disagreement stays off until the benchmark shows that agreement between Fast drafts predicts Balanced-level quality for that task type.

### Roster

| Model | Role | Why | Watch out for |
| --- | --- | --- | --- |
| Fable 5.2 (Max) | Deep editor | Highest index (65) | Shares the 50% Fable cap; use only where it edits |
| Opus 5.5 (Max) | Drafter | Index 59, strong writer | Max 5x quota |
| GPT-6.2 Sol / Astra (Plus) | Drafter, editor | Index 57 / 62; Sol is cheap on quota | Astra has 6 to 50 messages per 5 h |
| Gemini 4 Carbon | Deep drafter | Index 60, third frontier family, images, video, long documents | $2 / $10 is a 50% promotion |
| Gemini 4 Hydrogen | Balanced auditor | Index 54 at about 40% of Carbon's cost |  |
| Kimi K3.1 Pro | Creative and business drafter | Index 46, best 3D design score listed | Only Moonshot AI (China) serves it under no-retention terms, at $2 / $10 |
| Qwen4 Max | Image and video seat | Index 43, multimodal input | New (16 Nov); Alibaba Cloud, China |
| DeepSeek V4.1 Flash | Fast drafter | Index 33, very cheap even under privacy filters ($0.09 / $0.18) | Pin the 1017 snapshot |
| Muse Ember (Meta) | Utility fallback | Index 36 at $0.10 / $0.50, very fast |  |
| Qwen3.5 35B, Gemma 4 26B | Private tier | Two families, both fit in 32 GB one at a time | Raise context above 2,048 |

Dropped from ChatGPT's list: Grok 4.7 (index 35 at $7.77 per task), GLM 5.3, Step 5 Preview, Mistral Large 4 (26 to 32 for $2 to $5 per task), gpt-oss-120b (index 4), Gemini 3.8 Flash (Hydrogen is much stronger), GPT-6 Luna via OpenRouter (already in Codex), and free models, which log prompts.

The index is a floor for whether a model is good enough to seat, not a ranking for your work: it has no creative or planning tasks, and its cost per task is measured at maximum reasoning. Your benchmark decides who keeps a seat.

### Privacy and region warnings

- OpenRouter account privacy setting: **no providers that train on data**, with Google's Safety Retention allowed (kept for abuse checks, not trained on). Set in OpenRouter, so a code bug can't loosen it. The request also sends `zdr`/data-policy preferences as a second guard; confirm the exact parameter names against OpenRouter's provider-routing docs at build time.
- Projects on a private chip run in the Private tier only. No zero-retention cloud mode is built.
- Models hosted in China (Kimi via Moonshot AI, Qwen4 Max via Alibaba Cloud) show a small badge on the seat and one quiet line under the brief: "Hosted in China. Fine for project ideas; leave out personal or sensitive details."
- Free-tier models never run, because they log prompts.

## Money and usage

The hard limits sit outside the code: a $10 monthly credit limit on the OpenRouter key, and Claude usage credits and Codex extra credits switched off (they are). Inside the app, every run shows its expected cost before Convene and stops at its cap.

### Budgets

| Limit | Value | Enforced by |
| --- | --- | --- |
| OpenRouter per month | $10 | Credit limit on the key in OpenRouter |
| Per run | Fast $0.05, Balanced $0.40, Deep $1.50 (editable) | App stops before the next call would pass it |
| Monthly guard | Warn when a run would use more than 30% of what's left this month | Preflight |
| Claude Max 5x | No dollar cost; preflight estimates Claude messages per run | Usage credits off, so an empty plan fails instead of billing |
| ChatGPT Plus | No dollar cost; preflight estimates Codex messages per model | Extra credits off |

At $10 a month that is roughly 50 Balanced runs, or 15 to 20 Deep runs, or a mix, plus learning-loop tests run at OpenRouter's batch price. Subscription quota is the tighter limit on busy weeks, which is why preflight shows both.

### Preflight line, before Convene

Example: `Balanced · 3 seats · ~4 Claude + 3 Codex messages · OpenRouter ~$0.15 · 1 China-hosted seat`. Clicking it shows per-seat estimates and current limits. Estimates use per-provider prices at the effort level the run will use, not benchmark numbers.

### When a seat runs out mid-run

First release: the run **pauses and asks**. Keep waiting, continue without that seat (if two drafts remain), or swap to a model you pick now. Finished stages are kept, and a stopped run can resume after the provider resets. The receipt records every wait and swap, and a swapped draft or editor marks the result "partially substituted".

Detection, using what each provider actually returns: Claude result `api_error_status` 429 or 402, Codex limit errors, OpenRouter 429 with `retry-after` or a 402 when credit runs out, and Ollama load errors. Short per-minute limits wait up to 60 seconds; daily or weekly limits pause the run.

Later, after the benchmark: pre-approved understudies ("the bench"), so a run can continue without asking. They stay inside the approved request, which keeps the app's no-substitution rule intact.

### Reasoning effort per role

Drafts medium, reviews low, editor high. Hidden reasoning is billed as output, so on Kimi ($10 per million output tokens) effort settings move cost more than model choice does.

## Lenses and specialist tables

A lens is a short versioned file that gives a seat a method and a checklist, with deeper knowledge loaded only when the task needs it. The chair decides who thinks; the lens decides how.

### Lens file

```yaml
id: simplicity
version: 1
title: Simplicity editor
inspired_by: "Product-subtraction habits often credited to Steve Jobs; not a simulation of him"
method:
  - State the product in one sentence a stranger understands
  - List every feature and mark which ones that sentence needs
  - Propose the smallest version you could demo tomorrow
checks:
  - Can a first-time user succeed without reading?
  - What did we remove, and what breaks if we remove more?
output_adds: ["Cut list", "One-sentence pitch"]
red_flags: ["Feature added to please everyone", "Settings instead of decisions"]
knowledge: [skills/web-art-direction/SKILL.md#principles]
modes: [plan, review, decide]
```

Rules: only `method`, `checks`, `output_adds` and `red_flags` go into the prompt (about 300 tokens). Linked skills are summarised once into a cached digest and attached only when the mode and project match. Lenses point at existing `skills/*/SKILL.md` files but never copy or edit them, so your job-search and private project toolkits stay as they are.

### Personas

Personas don't make answers more accurate, so they stay out of Plan, Review and Decide. In Brainstorm they help: sampling different perspectives widens the range of ideas. Brainstorm seats therefore get a sampled perspective on top of their lens (for example "a speedrunner", "a parent with ten minutes a day", "a sound designer"). Named-person lenses are method summaries, never impersonations.

### Starting tables

| Table | Lenses | Notes |
| --- | --- | --- |
| Game Studio | Systems, Player experience, Godot technical, Scope keeper | A private project chip attaches the project map read-only |
| Audio Lab | DSP correctness, Sound design taste, Plugin UX and release | Uses the `juce-dsp`, `audio-ml-lab`, `plugin-release` skills |
| Boardroom | Simplicity editor, Customer evidence, Indie economics, Skeptic | Indie economics covers your time, money and support load |
| Design Studio | Art direction, Usability, Accessibility, Build cost | Reuses Web Studio skills |
| AI Engineering | Architecture, Failure modes and security, Evaluation | For BeanieKit itself |
| Career Panel (later) | Hiring manager, Recruiter screen, Plain-language editor | Read-only on job-search outputs; uses your human-writing skill; never sends anything |

A "Test lens" button runs a new lens once against a saved brief next to a no-lens draft from the same model. If nothing changes, the lens is decoration and gets cut.

## Interface

Setting up a run should take about ten seconds: type the brief, check the suggested table, press Convene. Pixel art is used for the table and its props only; all text stays in system fonts. Tokens follow the addendum (charcoal `#151C22`, cream `#F5EAD4`, teal `#65C9BC`, brass `#DAB76C`).

### Main screen

1. **Table with six chairs**, each a real SwiftUI button with a VoiceOver label ("Chair 2, GPT-6.2 Sol, Systems lens, subscription"). Empty chairs show a plus.
2. **Placard** in front of each seat shows its lens. Small badges on the seat: lock (local), cloud (subscription), coin (OpenRouter), and a small flag badge for China-hosted models.
3. **Gavel token** in front of the seat holding the challenge role, placed automatically on a family different from the leading draft; drag it to move it.
4. **Brief field** with a project chip on its left. A private chip turns the table to Private and locks cloud seats.
5. **Controls row:** Mode (Plan, Review, Brainstorm, Research, Decide) · Table (saved teams) · Tier (Auto, Fast, Balanced, Deep, Private) · "High stakes" toggle · **Suggest table** · **Convene**.
6. **Preflight line** above Convene with messages, dollars and warnings.

### Picking a seat

Clicking a chair opens a popover: Recommended (2 or 3 picks), Available (grouped by Subscription, OpenRouter, Local, with prices and badges), and Lens. Unavailable models stay visible, greyed out, with the reason ("Codex limit, resets 14:20").

### While it runs

Chairs glow while working and show a cross on failure. A stage strip shows Drafts · Review · (Challenge) · Edit · Audit, with skipped stages greyed and the reason on hover ("drafts agreed"). Pause, Cancel and a collapsible log.

### Result

- A rendered document: answer first, then the work, risks and alternatives, sources.
- **Margin notes** on contested claims: who disagreed, their evidence, and the editor's ruling. Lost dissent stays visible.
- Claim marks: verified source, reasoned, agreed but unverified, not verified.
- **Receipt** at the bottom, styled as a small pixel till slip: calls per provider, Claude and Codex messages, OpenRouter dollars, time, skipped stages, swaps, and what left the Mac. When the solo comparison ran, its blind A/B buttons sit here.
- Actions: Copy, Save to project, Export Markdown, Follow up. Confirming a decision and turning it into a Work task keep working as they do now.

Later: Fork from here (rerun Edit with a dissent adopted), a bench row of understudy stools, and the lens editor.

## The learning loop

The table learns which seats, stages and effort levels actually change the final document for each kind of task, and proposes cutting the ones that don't. A cut needs a cheap screening test, a live trial with controls, and your approval. With your volume this reliably catches big quality drops but not small ones, so every applied cut stays labelled provisional.

### What every run records (no extra calls)

| Signal | Source | Tells you |
| --- | --- | --- |
| Spine winner | Borda ranking | Whose draft is usually best for this task type |
| Accepted contributions | Grafts and accepted objections, with source tags | Whether a seat adds anything even when it doesn't win |
| Redundancy | Similarity between drafts, from a free local embedding model | Two seats saying the same thing |
| Gate and evidence outcomes | Did the challenge or the evidence check change a central claim | Whether those stages pay off |
| Audit catches | Audit findings the editor then fixed | Whether the audit earns its call |
| Your verdict | Confirmed decisions, your edits, blind A/B against solo | Ground truth, weighted above any model judge |
| Cost | `usage.cost`, messages, tokens, cache hits, time | The bill |

### What changes automatically

Only things that don't change what the models see: prompt caching (identical charter and lens text first, one OpenRouter `session_id` per run), cached lens and project digests, and evidence reused within a session.

### What needs a test: the two-stage rule

A suggestion is triggered when, for example, a seat hasn't won or had a contribution accepted in its last 15 runs of a task type, two seats' drafts are near-duplicates in 70% of runs, or the challenge stage changed nothing in 10 runs.

1. **Screen offline, on cached drafts.** Rerun only the stages the change affects (usually Edit and Audit, about 2 calls per brief) on the 12 most recent briefs of that task type, at OpenRouter's batch price. Two judges from families outside both setups compare each pair in both orders; you judge 4 of the pairs. Reject if the proposal loses 8 or more of the decisive pairs, misses any planted flaw, or loses any pair you judged. Ties don't count as passes.
2. **Live trial.** Apply the change provisionally. For the next 20 runs of that task type, 1 in 4 also runs the old setup quietly, and you get a blind A/B when convenient. Track a simple Beta posterior on "the new setup wins". Revert automatically if the chance its true win rate is below 45% goes above 80%. Keep it once at least 10 comparisons are in and the chance it is below 40% is under 20%. Then controls drop to 1 run in 20, permanently.

Why two stages: the screen alone is weak (a change that truly wins only 35% of the time still passes it about 42% of the time with 12 pairs), but it is cheap and filters out the clearly bad ideas. The live trial is what protects quality. Your judgments count most, because model judges favour their own family.

Each change arrives as an Efficiency suggestion card in Workshop with its evidence, the test cost and the projected monthly saving. One click applies or rejects it.

### The registry stays current

- Weekly refresh from OpenRouter's `/api/v1/models` and `/api/v1/endpoints/zdr`, and from the Codex model cache. Promotions and price jumps over 50% on seated models are flagged.
- New models enter as candidates. One takes a seat only after a 6-task mini benchmark at batch price shows it beats the current holder of that role at similar or lower cost.

### What it never does

It never hands seat choice to OpenRouter's Auto Router, which ranks models by what other users spend on, not by what adds a different view at your table. It never learns from models grading their own family, and it never applies a cut without your click.

## Benchmark and kill criteria

Roundtable has to beat cheaper ways of using one strong model. If it doesn't, it shrinks to whatever wins.

### Arms

| Arm | Setup | Why it is there |
| --- | --- | --- |
| Solo | Fable 5.2 or GPT-6.2 Astra, one answer | The obvious alternative |
| Self-refine | Same model: draft, critique itself, revise | Cheap improvement without other models |
| Best-of-3 | Same model, 3 drafts, picks and polishes one | Tests whether diversity matters or just more samples |
| One model, three lenses | One strong model drafting three times with different lenses or perspectives | May match the table at a fraction of the quota |
| Duo | Two families, cross-review, editor | Smallest real table |
| Balanced, spine + graft | The default | The plan |
| Balanced, fuse | Same drafts, the strongest editor rewrites from all of them in shuffled order | Fusion beat selection on open-ended text in a 2026 study |
| Deep | Four seats, Fable editor | Upper bound |

### Tasks

24 real tasks, 4 per area: game design (A private project, GAME_PROTOTYPE), BeanieKit architecture, audio and DSP (Publish Mode), research with checkable facts, visual and UX critique, business ideas. Review tasks get 3 planted flaws each. Eight tasks run twice to see run-to-run variation. Benchmark runs use OpenRouter batch pricing where possible.

### Measures

Your blind pairwise preference (primary, order randomised). Planted-flaw recall and false alarms. Citation validity: the share of cited URLs that resolve and contain the quoted text, computed, not judged. Constraint violations. Time, messages, dollars.

### Kill criteria

| If | Then |
| --- | --- |
| Balanced doesn't beat Self-refine in at least 60% of your blind comparisons | Default becomes Self-refine plus one cross-family review; the table stays for Brainstorm |
| One model with three lenses ties Balanced | That becomes the default; OpenRouter seats move to Deep |
| Duo is within 5 points of Balanced | Default seats drop to 2 |
| Fuse beats spine + graft for a mode | That mode switches to fuse |
| Runs where the gate opened score no better than skipped ones | Remove the Challenge stage |
| Audit changes fewer than 10% of results and catches no planted flaw | Audit becomes Review-only |
| A seated model lowers win rate when added | It loses its seat |

Twenty-four tasks give a rough signal, not proof. The in-app solo comparison keeps adding real cases, so revisit this table after 30 and after 60 real runs.

## Roadmap

The MVP is M0 to M4: the new protocol, OpenRouter and Fable support, the table interface and a pilot benchmark. Claude Code builds all five in one unattended pass (next section), with automatic gates between milestones instead of stops. Your judgments on the benchmark come after you try the app, and they decide the defaults and which later items get built.

### M0. Baseline (Codex can do this now)

- Git is already set up (`main`, clean, 7 commits as of 22 Nov). Create the `roundtable-v2` branch.
- Full Swift, native UI and Python test runs on the Mac, counts recorded in `docs/roundtable/AUDIT.md` as the baseline every later gate compares against.
- Look for other workspaces holding saved Roundtable sessions (`find ~/Documents ~/Code -path "*local-data/roundtable/sessions.sqlite"`) and record the result. Don't move or merge any data.
- **Done when** the baseline and the sessions finding are recorded. App behaviour is unchanged.

### M1. Protocol v2 inside the existing pipeline

- New turn types in `AutoTeam.swift` / `TeamExecution.swift`: structured draft, cross-review with Borda ranking, headroom gate, edit (spine + graft, or fuse in Brainstorm), audit. The current sequence stays available as "Classic", and saved teams reopen unchanged.
- JSON schema per turn type (`--json-schema` for Claude; schema in prompt plus validation for Codex and Ollama; one repair attempt).
- Draft length target of 600 to 1,200 words of content; reviews stay short.
- Session payload v2 fields in `RoundtableStore.swift` behind a payload version; old sessions open unchanged.
- **Done when** all existing tests pass, new turn types pass with fixture replies, and a Classic session saved before the change reopens and reruns identically.

### M2. Providers, costs and limits

- `api_turn.py` for OpenRouter: stdlib HTTP, same sandbox profile and reply contract as `team_turn.py`, key from Keychain passed only to the child process.
- `TeamModel.validate()` accepts `claude-fable-*` and an `openrouter` provider with an allowlist from the registry. Paid OpenRouter models allowed; `:free` models blocked.
- Model registry (app-level SQLite) with weekly refresh, prices actually paid, family, region and privacy class.
- Preflight: dollar and message estimates, per-run caps, monthly guard. Usage ledger. Pause-and-ask on empty.
- Local: raise Ollama context per model after a free-memory check; measure tokens per second for Qwen3.5 35B and Gemma 4 26B.
- Record a new decision (D-entry) in `DECISIONS_AND_OPEN_QUESTIONS.md`: OpenRouter allowed with a $10 key cap and no-training providers, superseding "no API spending" for this use.
- **Done when** one real run per tier completes, a forced quota error pauses correctly, and the receipt matches what the providers report.

### M3. The table interface

- Table, chairs, placards, gavel, badges, tier control, high-stakes toggle, Suggest table, preflight line, run strip, result view with margin notes and receipt, China-hosted warning line.
- **Done when** a new task goes from typing to Convene in about 10 seconds, keyboard-only use works, and existing Roundtable, decision and follow-up UI tests still pass.

### M4. Benchmark (gate)

- Benchmark runner reusing the engine, with arms as configs. Write all 24 tasks from the repo's project docs (marked as drafts for you to edit), with planted flaws in the Review tasks.
- Pilot during the build: 6 tasks across 4 arms (Solo, Self-refine, Balanced spine + graft, Balanced fuse), automatic measures only (planted-flaw recall, citation validity, constraint checks, cost, time). Batch pricing where possible.
- An in-app "also ask one model alone" toggle for blind A/B on real runs.
- **Done when** the pilot results are in `BUILD_REPORT.md` and the full benchmark can be started with one command after you've tried the app.

### After M4, only if the data supports it

1. Learning loop (screen, live trial, Efficiency cards).
2. Research mode with Scout and the evidence check, including one drafter without the shared pack.
3. Bench understudies and empty-tank rules.
4. Auto climbing mid-run, if Fast-agreement predicts Balanced quality.
5. Extra Deep, Fork from here, lens editor, Career Panel.

Deferred on purpose: agents editing files from Roundtable, unlimited rounds, persona marketplace, image and video generation (OpenRouter can do these later through the same registry).

## Peer review: what changed

An independent reviewer that hadn't seen our discussion attacked the v2 plan and searched for counter-evidence. I checked its key sources and its statistics before accepting anything.

| Finding | Accepted? | Change in v3 |
| --- | --- | --- |
| Fusion beat best-of-N selection on open-ended text ("Making, not Taking, the Best of N", Cohere Labs) | Yes | Brainstorm fuses; other modes keep spine + graft; a fuse arm goes into the benchmark |
| The selection study v2 relied on is one unreviewed preprint | Yes | Claim softened to "mixed evidence" |
| Strong models share mistakes, so agreement isn't verification | Yes | "Agreed, unverified" label; shared unsourced claims go to the evidence check; audit never skipped because drafts agree |
| Hiding names doesn't stop self-preference | Yes | Editor from a different family than the spine's author; Borda count; length target; order shuffled |
| Two-seat tiers can't rank | Yes | Two-seat tiers use cross-review and a fixed editor |
| The 8-brief, 45% learning rule passes bad changes | Yes, but its replacement was also weak | Two-stage rule: offline screen plus live trial with a Beta posterior (section above) |
| Disagreement is a fragile escalation signal | Yes | Auto picks a tier up front; mid-run climbing waits for benchmark proof |
| Personas do help brainstorming diversity | Yes | Perspective sampling in Brainstorm; "one model, three lenses" benchmark arm |
| The AA index has no creative or planning tasks; its cost per task isn't comparable | Yes | Index used only as a floor; costs from per-provider prices at the effort used |
| Shared Scout evidence makes errors correlated | Yes | In Research mode, one drafter works without the shared pack |
| Overbuilt MVP | Yes | Extra Deep, the bench, Auto escalation, Fork and the learning loop move after the benchmark |
| Subscription quota is the real budget | Yes | Preflight shows Claude and Codex message estimates |
| Stale and contradictory text in v2 (tier names, Groq, `:free` rule, Python coordinator) | Yes | v3 written fresh; v2 kept only as history |
| Who decides which claims are "central" | Yes | Defined in How a run works |
| OpenRouter sees prompts even with no-training providers | Noted | Private projects stay local; no cloud mode for private material |

Not accepted: dropping model-family diversity. Correlated errors are strongest among top models, which argues for adding other families, not removing them. The "one model, three lenses" arm will settle it on your own tasks.

## Building it: one unattended pass

Claude Code builds the whole MVP (M0 to M4) in one continuous run after you approve this plan and finish the checklist below. It doesn't stop between milestones or ask questions. It stops only if the Max weekly limit runs out or a blocker leaves nothing else to work on, and either way it leaves a progress file to resume from.

### Before you start (about 30 minutes, once)

1. Approve this plan. Export it (doc menu, Export, Markdown) and save it as `~/Code/BeanieKit/docs/roundtable/PLAN_V3.md`.
2. Update the tools: `claude update` (needs v2.1.321 or later for Fable 5.2), and check `codex --version` and `codex login status`.
3. In Claude Code, run `/usage`. Start early in your weekly cycle, with at least 60% of the weekly limit left. Usage credits stay off.
4. OpenRouter: create a key named BeanieKit with a $10 monthly credit limit, set Privacy to block providers that train on data, and add $10 of credit. Store the key in Keychain with `security add-generic-password -s "BeanieKit OpenRouter" -a openrouter -w` (it asks for the key without showing it).
5. Local models: `ollama pull qwen3.5:35b` and `ollama pull gemma4:26b` (about 40 GB). Leave Ollama's cloud features disabled, as the app requires.
6. Run the existing native UI test once by hand (`bash scripts/test-native-ui.sh`) and grant any macOS permission it asks for, so nothing pops up during the unattended run.
7. Create the two setup files under Setup files below (or ask me to place them).
8. Plug in the charger, quit BeanieKit and other heavy apps, and start the run with the command in the handoff section.

### How it keeps going on its own

- **Interactive session, left open.** Only an open Claude Code session waits for a 5-hour limit to reset and then continues by itself (on by default). Headless `claude -p` doesn't, so the build runs in a normal terminal session under `caffeinate`, which keeps the Mac awake.
- **Auto mode.** A classifier approves actions instead of you. Narrow allow rules cover routine build, test and git commands; deny rules block pushing, credential files and anything outside the repo. Auto mode falls back to asking after 3 blocked actions in a row (20 in total), so the prompt tells Claude never to retry a blocked action in a different form, but to log it and move on.
- **Claude Code's own sandbox stays off.** BeanieKit already runs model calls inside macOS `sandbox-exec`, which can't run inside another sandbox. Auto mode and the deny rules do the guarding.
- **No questions mid-run.** Where this plan is silent, Claude picks the simplest option that fits it, logs it under "Builder choices to review", and carries on.
- **Weekly limit.** If that runs out, the session can't continue by itself. `PROGRESS.md` holds exact resume steps; resuming takes one line.
- **Branch.** All work goes to a `roundtable-v2` branch with one commit per finished step. `main` stays untouched and nothing is pushed.

### Using models efficiently during the build

| Role | Model | Effort | Does |
| --- | --- | --- | --- |
| Lead (main session) | Opus 5.5 | Medium; high for design steps | Plans each step, writes the core Swift orchestration, integrates |
| explorer | Haiku 5.5 | Low | Finds code and summarises files, so the lead never reads large files itself |
| implementer | Sonnet 5.5 | Medium | Writes code and tests from a precise brief from the lead |
| ui-builder | Sonnet 5.5 | High | SwiftUI table, seat popover, result view, receipt |
| test-runner | Haiku 5.5 | Low | Runs builds and tests, returns only failures with the relevant lines |
| reviewer | Fable 5.2 | High | Design check before M1, then one diff review per milestone (about 5 calls in total) |
| cross-check | GPT-6.2 Sol via `codex exec --sandbox read-only` | Medium | One second opinion per milestone from another model family; skipped if Codex errors |

Rules: subagents get self-contained briefs and skip CLAUDE.md where possible. Raw logs never enter the lead's context. Parallel subagents only for independent work. Haiku does anything that is searching, summarising or running commands.

### Automatic gates between milestones

Each milestone ends with the full test suite (Swift core, Python, and native UI where it runs), the Fable review with its findings fixed or logged, the Codex cross-check logged, a commit, and `PROGRESS.md` updated. If a gate still fails after 3 fix attempts, the blocker is logged, the milestone is marked partial, and work continues on everything that doesn't depend on it.

### Live calls allowed during the build

OpenRouter up to $2 in total (tracked from `usage.cost`; the $10 key cap is the backstop), up to 30 Claude and 30 Codex calls through the app's own wrappers, and local Ollama runs as needed. The test harness generates the approval files for these calls under this pre-authorisation. The app's one-use approval for normal use stays unchanged.

### What you get at the end

- The `roundtable-v2` branch with the app built, and all tests passing or their failures listed.
- `docs/roundtable/BUILD_REPORT.md`: what was built, test evidence, pilot benchmark numbers, builder choices to review, known gaps, and a 5-step manual check.
- Nothing merged into `main` and nothing pushed. You merge after trying it.

### Setup files

`~/Code/BeanieKit/.claude/settings.json`:

```json
{
  "permissions": {
    "allow": [
      "Bash(swift build)", "Bash(swift build *)", "Bash(swift test)", "Bash(swift test *)",
      "Bash(python3 -m unittest *)", "Bash(bash scripts/verify.sh)",
      "Bash(git status)", "Bash(git diff *)", "Bash(git log *)", "Bash(git add *)",
      "Bash(git commit *)", "Bash(git switch roundtable-v2)", "Bash(git switch -c roundtable-v2)",
      "Bash(ollama list)", "Bash(ollama ps)",
      "Bash(codex exec --sandbox read-only *)"
    ],
    "deny": [
      "Bash(git push *)", "Bash(git reset --hard *)", "Bash(git clean *)",
      "Bash(git switch main)", "Bash(git checkout main)", "Bash(git merge *)",
      "Bash(sudo *)", "Bash(brew *)", "Bash(ollama pull *)", "Bash(ollama rm *)",
      "Bash(security find-generic-password *)",
      "Read(~/.ssh/**)", "Read(~/.codex/auth.json)", "Read(~/.claude/.credentials.json)",
      "Edit(~/.claude/**)", "Edit(~/.codex/**)"
    ]
  }
}
```

`~/Code/BeanieKit/.claude/agents/`, one file per subagent:

```markdown
--- explorer.md ---
name: explorer
description: Find code and summarise files for the lead. Read-only.
tools: Read, Grep, Glob
model: haiku
effort: low
omitClaudeMd: true
---
Answer the lead's question about the codebase in under 200 words with file paths and line numbers. Never paste whole files.

--- implementer.md ---
name: implementer
description: Write code and tests from a precise brief.
model: sonnet
effort: medium
---
Implement exactly the brief. Follow existing patterns in the files you touch. Add or update tests. Return changed paths and what you ran.

--- ui-builder.md ---
name: ui-builder
description: Build SwiftUI views for Roundtable from a brief.
model: sonnet
effort: high
---
Build native, accessible SwiftUI (VoiceOver labels, keyboard focus, Reduce Motion). Follow the existing retro styling and PLAN_V3 Interface section.

--- test-runner.md ---
name: test-runner
description: Run builds and tests and report failures concisely.
tools: Bash, Read
model: haiku
effort: low
omitClaudeMd: true
---
Run the commands given. Report pass/fail counts and, for each failure, the test name and at most 20 relevant lines. Never fix anything.

--- reviewer.md ---
name: reviewer
description: Milestone design and code review. Use only at gates.
tools: Read, Grep, Glob, Bash
model: fable
effort: high
---
Review the diff since the last milestone against PLAN_V3. List real problems by severity with file and line, and say what to change. No style nits.
```

## Implementation handoff prompt

After the checklist in the previous section, start the run in Terminal:

```bash
cd ~/Code/BeanieKit && caffeinate -dimsu claude --permission-mode auto --model opus
```

Paste the prompt below as the first message, then leave the session open. Don't close the terminal; that's what lets it wait out 5-hour limits and continue. To resume after a weekly-limit stop, open a session the same way and send: `Read docs/roundtable/PROGRESS.md and continue the Roundtable v2 build from the recorded next step, under the same rules.`

```markdown
# Build Roundtable v2 in BeanieKit, unattended, start to finish

You are building the Roundtable v2 MVP (milestones M0 to M4) in
~/Code/BeanieKit in ONE continuous, unattended pass. The owner approved
the spec, has completed the setup checklist, and will not be watching.
Do not ask questions and do not stop between milestones. Work until M4 is
done or nothing unblocked remains.

## Read first
1. docs/roundtable/PLAN_V3.md: the approved spec. It overrides every
   earlier Roundtable plan, prompt or design doc in the repo.
2. AGENTS.md, docs/FEATURE_STATUS.md, docs/DECISIONS_AND_OPEN_QUESTIONS.md.
3. If docs/roundtable/PROGRESS.md exists, you are resuming: continue from
   its recorded next step and don't redo finished work.

## Facts
- Orchestration is Swift (Sources/BeanieKitCore). Python only wraps one
  sandboxed provider call (roundtable/team_turn.py, live_service.py).
  Don't create a separate Python engine.
- Git: main is clean. Work only on branch roundtable-v2. Commit after every
  finished step with a clear message. Never push, merge or switch to main.
- Subscriptions: Claude Max 5x (Fable 5.2 included up to 50% of weekly
  use), ChatGPT Plus with Codex. Usage credits are off.
- OpenRouter key: macOS Keychain, service "BeanieKit OpenRouter", account
  "openrouter". The app and test harness read it in code. Never print,
  log or commit it.
- Ollama has qwen3.5:35b, gemma4:26b and qwen3.5:9b installed. Don't pull
  or remove models.

## How to use models (save usage)
You are the lead on Opus. Delegate through the subagents in .claude/agents:
- explorer (Haiku): any search or file summary. Don't read large files
  yourself.
- test-runner (Haiku): every build and test run. Raw logs never come back
  to you, only failures with the relevant lines.
- implementer (Sonnet): code and tests from your precise brief. Give
  self-contained briefs: files, interfaces, acceptance checks.
- ui-builder (Sonnet, high effort): SwiftUI work.
- reviewer (Fable): once before M1 (design check of your M1 plan) and once
  at each milestone gate (diff review). No other Fable use.
Keep your own effort medium; use high only for designing the turn types,
the gate and the storage migration. Run subagents in parallel only for
independent work. At each gate, also ask Codex for a read-only second
opinion: codex exec --sandbox read-only "<review brief with the diff
summary>". If Codex errors or is out of quota, log it and continue.

## Order (no pauses between milestones)
M0 baseline -> M1 protocol -> M2 providers, costs and limits ->
M3 interface -> M4 benchmark pilot. Follow PLAN_V3's Roadmap and
"Building it" sections exactly, including:
- Keep the current Roundtable sequence as "Classic". Saved sessions must
  reopen unchanged. Write migration tests before changing the store.
- Record the OpenRouter owner decision as a new D-entry in
  DECISIONS_AND_OPEN_QUESTIONS.md during M2.
- M4 is a pilot only: 6 tasks, 4 arms, automatic measures. Write all 24
  tasks as drafts for the owner.

## Gate after every milestone
1. test-runner: full Swift tests, Python tests, native UI tests where they
   run; compare against the M0 baseline. No previously passing test may
   fail.
2. reviewer (Fable) on the milestone diff; fix real problems.
3. Codex second opinion; fix or log.
4. Commit, then update PROGRESS.md.
If a gate still fails after 3 fix attempts: log the blocker, mark the
milestone partial, and continue with work that doesn't depend on it.

## Hard rules
- Keep every existing safety mechanism: sandbox-exec profile, one-use
  SHA-256 approvals, auth check per turn, clean environment, Claude
  --safe-mode --restricted --setting-sources "".
- Don't touch Storage Guardian, Butler, Workshop internals, job-search
  files, game tooling, global Claude or Codex settings, plugins or MCPs.
- Never read, copy or store Claude or Codex login tokens.
- OpenRouter: paid models allowed, :free model IDs blocked, the account's
  no-training privacy setting must not be bypassed.
- No new third-party dependencies. Stdlib Python, Swift and the system
  SQLite only.
- Live calls during this build, in total: OpenRouter at most $2 (sum
  usage.cost and stop at $1.80), at most 30 Claude and 30 Codex calls via
  the app's wrappers, local Ollama as needed. Your test harness may create
  the one-use approval files for these calls; this is the owner's
  pre-authorisation. Normal app approvals stay unchanged.
- Never claim a test passed unless you ran it.

## Staying unattended
- Never ask the owner anything. Where the spec is silent, choose the
  simplest option consistent with it, record it under "Builder choices to
  review" in PROGRESS.md, and continue.
- If an action is blocked by permissions or auto mode, don't retry it in a
  different form. Log it as a blocker, pick another route or other work.
- If you hit a usage limit, stop cleanly after updating PROGRESS.md. The
  session continues on its own after a 5-hour reset.

## PROGRESS.md (update after every finished step)
Current milestone and step, done items with commit hashes, files changed,
commands run with exit codes, test counts against the baseline, live call
tally (OpenRouter $, Claude calls, Codex calls), blockers, builder
choices, and the exact next step to resume from.

## When finished
Build the app from roundtable-v2. Write docs/roundtable/BUILD_REPORT.md:
what was built per milestone, test evidence, pilot benchmark results,
builder choices to review, known gaps, and a 5-step manual check for the
owner. Leave main untouched and push nothing. End with a short summary.
```

## Yhteenveto suomeksi

Roundtable rakennetaan olemassa olevan tiimiputken päälle, ei alusta. Eri malliperheet kirjoittaa omat luonnoksensa näkemättä toistensa vastauksia, arvioi toistensa luonnokset tietämättä kuka ne kirjoitti, ja lopullisen dokumentin kokoaa malli eri perheestä kuin paras luonnos. Riitakierros ajetaan vain jos luonnokset on oikeesti eri mieltä jostain tärkeästä.

Vertaisarviointi muutti muutaman jutun. Se että mallit on samaa mieltä ei enää tarkoita että asia on totta, koska vahvat mallit tekee usein samat virheet. Ideoinnissa luonnokset yhdistetään eikä valita yhtä, ja siellä myös eri näkökulmat auttaa. Oppimissilmukan tilastot oli liian heikot, joten nyt muutos vaatii ensin halvan testin ja sitten oikean kokeilujakson, ja sinä hyväksyt sen.

Mallit: Clauden puolelta Fable 5.2 kuuluu Max-tilaukseen (max puolet viikkokäytöstä), joten se toimii Deep-tason editorina. OpenRouterista tulee Gemini 4, Kimi K3.1 Pro, Qwen4 Max, DeepSeek Flash ja Muse Ember, ja avaimelle laitetaan 10 dollarin kuukausikatto. Kiinassa hostatuissa malleissa näkyy pieni varoitus. Yksityiset projektit pysyy aina koneella.

Ensimmäiseen versioon tulee neljä tasoa (Fast, Balanced, Deep, Private), ja jos joku malli loppuu kesken, ajo pysähtyy ja kysyy. Muut hienoudet tehdään vasta kun benchmark on näyttänyt mikä oikeesti toimii.

Rakentaminen: kun hyväksyt suunnitelman ja teet aloituslistan (OpenRouter-avain Keychainiin, mallit Ollamaan, natiivi UI-testi kerran käsin), Claude Code rakentaa koko ensimmäisen version yhdellä kertaa omaan branchiinsa ilman että sun tarvii tehdä mitään. Opus johtaa, halvemmat Haiku ja Sonnet tekee rutiinityöt, Fable katselmoi jokaisen vaiheen lopussa ja Codex antaa toisen mielipiteen. Lopuksi saat BUILD_REPORT-tiedoston ja valmiin appin kokeiltavaksi.

## Sources

Pages opened 22 Nov 2026. Prices, limits and model lists change often; the registry rechecks them weekly.

**Research on multi-agent methods**

- [Zhu et al., Demystifying Multi-Agent Debate, ACL Findings 2026](https://aclanthology.org/2026.findings-acl.1694/)
- [Choi et al., Debate or Vote, NeurIPS 2025](https://arxiv.org/abs/2508.17536)
- [Zhao et al., When Debate Helps, Oct 2026](https://arxiv.org/abs/2610.04686)
- [Bertalanič & Fortuna, The Cost of Consensus](https://arxiv.org/abs/2605.00914)
- [Maryanskyy, The Selection Bottleneck](https://arxiv.org/abs/2603.20324)
- [Khairi et al., Making, not Taking, the Best of N (Fusion-of-N)](https://arxiv.org/abs/2510.00931)
- [Wang et al., Mixture-of-Agents](https://arxiv.org/abs/2406.04692)
- [Li et al., Rethinking Mixture-of-Agents (Self-MoA)](https://arxiv.org/abs/2502.00674)
- [Kim et al., Correlated Errors in Large Language Models](https://arxiv.org/abs/2506.07962)
- [Goel et al., model mistakes become more similar with capability](https://arxiv.org/abs/2502.04313)
- [Panickssery et al., LLM evaluators recognise and favour their own generations](https://arxiv.org/abs/2404.13076)
- [Self-preference under authorship obfuscation](https://arxiv.org/abs/2512.05379)
- [Zheng et al., personas in system prompts, EMNLP Findings 2024](https://aclanthology.org/2024.findings-emnlp.888/)
- [Deng, Brucks & Toubia, persona sampling and idea diversity](https://arxiv.org/abs/2602.20408)
- [Pishehvar et al., Evaluating Escalation Signals for LLM Routing](https://arxiv.org/abs/2610.07354)
- [Ong et al., RouteLLM, ICLR 2025](https://arxiv.org/abs/2406.18665); [Chen et al., FrugalGPT](https://arxiv.org/abs/2305.05176)
- [Cemri et al., Why Do Multi-Agent LLM Systems Fail (MAST)](https://arxiv.org/abs/2503.13657)
- [Anthropic, How we built our multi-agent research system](https://www.anthropic.com/engineering/multi-agent-research-system)

**Models, plans and prices**

- [Artificial Analysis leaderboard](https://artificialanalysis.ai/leaderboards/models) and [methodology](https://artificialanalysis.ai/methodology/intelligence-benchmarking)
- [Claude Fable models on your plan](https://support.claude.com/en/articles/15424964-claude-fable-models-on-your-plan); [Claude Code model configuration](https://code.claude.com/docs/en/model-config); [Claude Code headless and bare mode](https://code.claude.com/docs/en/headless); [Claude Code legal and compliance](https://code.claude.com/docs/en/legal-and-compliance); Claude Code GitHub issues [79341](https://github.com/anthropics/claude-code/issues/79341) and [79386](https://github.com/anthropics/claude-code/issues/79386)
- [Codex pricing and Plus limits](https://learn.chatgpt.com/docs/pricing); [Codex app-server](https://learn.chatgpt.com/docs/app-server); [Codex SDK](https://learn.chatgpt.com/docs/codex-sdk)
- OpenRouter: [Batch API](https://openrouter.ai/docs/guides/features/batch-api), [ZDR](https://openrouter.ai/docs/guides/features/zdr) and [ZDR endpoint list](https://openrouter.ai/api/v1/endpoints/zdr), [provider logging](https://openrouter.ai/docs/guides/privacy/provider-logging), [provider routing](https://openrouter.ai/docs/guides/routing/provider-selection), [prompt caching](https://openrouter.ai/docs/guides/best-practices/prompt-caching), [usage accounting](https://openrouter.ai/docs/guides/guides/usage-accounting), [Auto Router](https://openrouter.ai/docs/guides/routing/routers/auto-router), [limits](https://openrouter.ai/docs/api-reference/limits)
- OpenRouter model pages: [Gemini 4 Carbon](https://openrouter.ai/google/gemini-4-carbon), [Kimi K3.1 Pro](https://openrouter.ai/moonshotai/kimi-k3.1-pro) and [its providers](https://openrouter.ai/moonshotai/kimi-k3.1-pro/providers), [Qwen4 Max](https://openrouter.ai/qwen/qwen4-max), [DeepSeek V4.1 Flash providers](https://openrouter.ai/deepseek/deepseek-v4.1-flash/providers), [Muse Ember](https://openrouter.ai/meta/muse-ember), [Step 5 Preview](https://openrouter.ai/stepfun/step-5-preview), [Nemotron 3 Ultra free](https://openrouter.ai/nvidia/nemotron-3-ultra-550b-a55b:free)
- [Ollama qwen3.5](https://ollama.com/library/qwen3.5), [gemma4](https://ollama.com/library/gemma4)

**Local files read**

- `~/Code/BeanieKit` (read-only audit, 22 Nov 2026)
- [Earlier review doc (v2, superseded)](https://claude.ai/artifact/LUUCBnTV2TAg33gBXgNQLc)
