# BeanieKit — Product Spec (2026-10-23)

## Vision

A personal, local-first creative development workstation for The Bearded Beanie. It should reduce time wasted switching between tools and re-explaining project context, improve plan quality, and keep limited Mac storage usable without risking irreplaceable assets. Intended for a 32 GB Apple Silicon Mac, Godot games (A game prototype, a private project), Publish Mode (C++/JUCE, audio ML, VST3/AU), filmmaking, audio post and future software projects. iOS/an unrelated side project is explicitly out of scope.

## Guiding principles

- **Distinct agents, different reasoning:** independent proposal stage to reduce groupthink; challenge and dissent before synthesis; evidence ledger; preserve alternatives.
- **Native-feeling macOS app:** menu-bar presence eventually; useful while agent tools are closed; a clear app window with actual project state.
- **Project context is explicit and versioned:** never silently reinterpret a user's settled decisions; always record constraints and human approvals.
- **Safety beats automatic deletion:** archive-then-verify; separate reversible move from irreversible removal; project assets protected by default.
- **Real proof before 'done':** test logs, builds, scene captures, host test reports, audio evaluations and reproducible actions.
- **Spending transparency:** fast/small model for routine tasks, expensive/deep models only for justified critical passes; hard job limits where supported.

## Primary navigation

1. **Overview** — Free SSD storage, configured server health, projects, recent sessions, blocked actions, model status.
2. **The Roundtable** — Brainstorming and planning board; agent participants; idea cards and branching alternatives; debate transcript; sourced evidence; final decision brief; convert to tasks.
3. **Projects** — Per-project brief and `AGENTS.md`, decisions, constraints, Git worktrees, current tasks, tool permissions and test recipes.
4. **Agent Studio** — Claude Code and Codex agent sessions, models and effort, branching/restarts, human approvals, task ownership, diff and test results.
5. **Web Studio** — Site-specific Roundtable, approved design directions, project inventory, browser-based visual testing, UX/a11y/performance reviews, preview and authorized deploy.
6. **Toolbox** — Available skills, verified plugins, MCP connections, CLI health, local Ollama/MLX models, per-project allowlists.
7. **Storage Guardian** — disk map; sources, folders and custom policies; server archives; backup verification; cleanup preview and audit history.

## The Roundtable: real planning, not character roleplay

### Roles

- **Facilitator / Chief of Staff:** keeps the actual problem in view and synthesizes. Must include dissent and next validation steps.
- **Creative Director:** genuinely distinct directions; emergent game, aesthetic and audio ideas.
- **Technical Architect:** feasibility, tradeoffs, integration into actual systems, scope and tests.
- **Producer / Business Strategist:** time budget, revenue paths, user adoption, distribution and maintenance.
- **Domain Specialist:** audio DSP, game audio, ML data, Godot graphics/animation, or the right domain for the current task.
- **Evidence Auditor:** separate facts vs claims requiring research. Future trusted browser/MCP phase adds real citations.
- **Critic / Red Team:** attempts to falsify assumptions and eliminate attractive but fragile proposals.

Not every request needs seven agents. Choose 1 for small tasks, 3 independent + critic + synthesizer for quick planning, 5 independent + 2 critics + synthesizer for deep sessions. Role mappings are configurable, and different model providers should have independent context.

### Sessions and output

1. **Intake:** objective, desired level of creativity, hard constraints, rough timeline, cost cap, selected project sources, success criteria.
2. **Independent divergent round:** keep outputs hidden from other agents until all proposals arrive; no consensus anchoring.
3. **Evidence check:** fetch and verify external claims with actual citations *when a research connector is authorized*. No fabricated citations.
4. **Cross-examination:** structured criticisms, competing strategies, unverified assumptions, unexpected alternatives.
5. **Revision:** agent-proposed improvements/retreats, limited rounds and timeout; stop infinite debate.
6. **Synthesis:** 1-3 recommended options, pros/cons, ranking rationale, strongest dissent, prototype idea, milestones, acceptance tests, risks, questions needing human approval.
7. **Decision:** user selects/edits/combines proposals; saved to project decision log and turns into `PLANS.md`/tasks only when explicitly approved.

### Roundtable modes

- **Spark (fast):** two/three agents, one challenge, concise alternatives.
- **War Room (deep):** independent ideation, evidence gathering, debate, multiple recommendations and feasibility evaluation.
- **Architecture Council:** compare libraries/engines/models/MCPs, specify interfaces and build milestones.
- **Red Team:** criticize an existing plan, source claims, cost, privacy, testability and business assumptions.
- **Audio Lab:** datasets, breath detection, inference latency, real-time DSP safety and test fixtures.
- **Game Design Studio:** mechanics, progression, animation/game-feel, shaders, audio and capture test plan.
- **Product Studio:** identify profitable, feasible digital product ideas with independent market validation.

The starter implements two session budgets (`quick` and `deep`) and three task types (`brainstorm`, `plan`, `review`). It does not yet implement source retrieval, an interactive debate canvas, revision conversations, or project decision persistence.

### Idea board / UI goals

Offer idea cards with descriptive names, supporting rationale, assumptions, practical effort, estimated risk and distinctive angle. Let the user pin, combine, reject or branch cards. Have a **"Show disagreement"** toggle and a **"What would change your mind?"** question for agents. Keep a human decision as the authoritative record. Do not average model votes as if statistically meaningful.

## Agent architecture

**v0.1**: macOS SwiftUI app invokes a Python `roundtable` runner. This process calls Claude Code non-interactive `claude -p` with built-in tools disabled and Codex `codex exec` in a read-only sandbox, in separate empty working directories. Each session is bounded by concurrency, timeout and (for Claude, estimated) cost cap. Optional Ollama provider is implemented but must be explicitly configured with a model.

**Later**: `Codex App Server` for full streaming threads, tool calls and approvals; Claude Agent SDK for agent events; Ollama HTTP/MLX/Apple Foundation Models for quick local reasoning, tagging and privacy-sensitive summaries. A deterministic central coordinator owns project state and gates; plugins/MCP grant only declared tools. A team cannot silently install plugins or edit its own permission policies.

Claude Code's *experimental interactive agent teams* are not the same as a noninteractive SDK session. We do not rely on these as the embedded app's runtime. The orchestrator manages separate processes until real adapter integration is implemented.

## Project memory

Separate durable fields: objective, confirmed user decisions, design constraints, open questions, ideas, evidence sources, model-assisted hypotheses, rejected options and approval history. Store as local SQLite plus exportable Markdown/JSON. Avoid pushing the full project into every agent prompt; provide bounded curated context. Support explicit user corrections and undo.

## Storage Guardian design

**Mac context:** limited 1 TB internal SSD, large Godot/Blender capture clips and audio/media outputs, a local server with Docker services and backup destinations. Treat all real server connection info as unknown until configured by the user.

- Scan only configured roots; apply rules to file types and declared categories, not raw LLM labels.
- Protect project source trees, working assets, external drives, Immich/family photo sources, user Documents, active recording locations and unknown file types by default.
- Downloads organizer suggests moves, categories and duplicate review. Moving Downloads into categorized folders does **not** free disk space; UI must never count it as reclaimed storage.
- Capture archive: minimum local age, only explicitly selected capture roots, direct upload to user-selected server remote, compare local SHA-256 to a fresh remote byte stream before marking verified; maintain a manifest.
- Local deletion: distinct manual action only *after* remote verification, safety grace and fresh checksum; log every irreversible action. Later consider reclaim policies with repeated opt-in and restore drills, never an AI prompt-triggered delete.
- Project code and small assets: encrypted versioned Restic backups; periodic consistency checks + actual restore tests. Archives and backups are different services and must be represented separately.
- Server unavailable? Never delete. Recording ongoing or recently modified? Never move. Missing receipt, inconsistent manifest or source changed? Stop and review.
- Low disk warning triggers recommendations, not emergency deletion without explicit permission.
- macOS sandbox: choose folders via user permission/security-scoped bookmarks in packaged builds; use `launchd`/background helper only after sign-off. Log decisions locally.

## Acceptance criteria for meaningful v1

- Create a project, attach briefs/repos and select authorized agent tools.
- Run a genuine mixed-Claude/Codex Roundtable, inspect individual outputs, debate and the report; errors are exposed not hidden.
- Generate an exportable plan with milestone and acceptance gates, requiring explicit user approval before acting.
- See correctly calculated SSD usage, identify configured capture/download candidates, archive test copies and prove a restore from the server.
- Confirm no active project file can be deleted by automated rules; ability to preview and audit all planned actions.
- Run Godot/Publish Mode checks with result evidence (at least a small smoke test per project).

## Security boundaries

Claude and Codex may inherit user-installed hooks/MCP configuration depending on settings. The first runner requests no model tool access, but does not constitute a hardened operating-system sandbox. Do not point it at sensitive repositories or run untrusted plugins without further isolation. Models can receive user brief text; warn about cloud processing. Avoid storing tokens in preferences, prompts or logs; use existing CLI authentication and macOS Keychain for future explicit credentials. Treat all external MCP output as untrusted. Privacy and source permissions are per project.

## Web Studio extension (v0.2)

Purpose: build distinctive, high-quality websites and product landing pages for Publish Mode, the creator portfolio and game showcases. Connect specialist art direction and content planning to real browser verification. Do not assume a React stack; prefer a simple static site when appropriate. A dedicated web Roundtable config, six local skills and a read-only inventory are included; browser MCPs, design board, test execution and deploy remain future work. For detailed phases and tool sources see `docs/WEB_STUDIO.md`.

## Unified Toolbox inventory (v0.3)

`configs/integrations.json` catalogs cross-project tools/skills/plugins/models; `configs/project_profiles.json` scopes recommendations. `toolbox/audit.py` is read-only; it cannot confirm actual third-party MCP/plugin registration. `scripts/link_shared_skills.py` previews and, only with explicit `--apply`, links canonical skills to both agents without overwriting existing paths. The native Toolbox screen exposes these read-only checks. See `docs/WORKSTATION_STACK.md`.
