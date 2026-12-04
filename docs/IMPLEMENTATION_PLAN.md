# BeanieKit Implementation Plan

## Stage 0 — Functional local starter (delivered)

- [x] CLI Roundtable config with independent roles, challenge and synthesis.
- [x] Real Claude/Codex adapters gated behind explicit `--run`; missing provider surfaces failure.
- [x] CLI read-only Storage Guardian and verified-archive pathways, no default capture paths or deletion.
- [x] Native SwiftUI prototype source with Roundtable and Guardian triggers.
- [x] Automated Python unit tests and a manifest of what remains unverified.
- [ ] **Mac-only acceptance required**: Xcode compile, provider authentication, permission prompts, real command events, file access.

## Stage 0b — Web Studio starter extension (v0.2, delivered)

- [x] Site-specific Web Roundtable configuration and six portable local skill definitions.
- [x] Curated official plugin/MCP/review-tool catalog with install and permissions guidance.
- [x] Read-only website source inventory CLI and SwiftUI Web Studio section.
- [x] Eight additional tests for the website inventory and skill/team manifests.
- [ ] **Mac-only acceptance required**: SwiftUI build, real CLI agent runs, manual install/discovery of chosen plugins, browser interaction and release permissions.
- [ ] Real visual design board; Playwright screenshots; axe/Lighthouse results; preview deployments.

## Stage 0c — Unified Toolbox and Mac audit (v0.3, delivered as source)

- [x] Include the separate, original read-only Mac audit inside the ZIP.
- [x] Create 99-entry cross-project catalog of CLI, MCP, plugins, agents, external skills, models and included custom skills.
- [x] Supply 21 canonical custom SKILL.md directories (including the 6 web skills and Roundtable skill), ready to link into Claude and Codex.
- [x] Add safe default-preview symlink linker; refuses to overwrite existing skill installations.
- [x] Add native Toolbox screen with read-only audit and link preview actions.
- [x] Include per-project profiles for a game prototype, a private project, Publish Mode, web sites, BeanieKit.
- [ ] **Mac-only validation:** real installed-tool scan, plugin health checks, active MCP connections, Xcode compile, agent skill discovery and third-party plugin permission review.
- [ ] External plugin/MCP installation, local model download and automated tool integration are not implemented and remain user-approved steps.

## Stage 1 — Make Roundtable genuinely interactive

Create a durable SQLite session store with a canonical `Brief`, `AgentAssignment`, `Response`, `Claim`, `Evidence`, `Challenge`, `Proposal`, `Decision` and `ActionPlan` schema. Expose streamed progress, per-agent reply inspection, compare/branch UI, user intervention between rounds and explicit budget controls. Do not start coding agents in write mode during brainstorming. Use proper Codex App Server and Claude Agent SDK adapters after CLI-backed semantics are validated.

**Done when** a local integration test can start, interrupt, resume, and export an agent council, and can show two contradictory options without losing them in a consensus summary.

## Stage 2 — Source-aware project planning

Add scoped project imports (selected repository, `AGENTS.md`, `CLAUDE.md`, specs, latest decisions, curated captures/benchmark summaries). Build evidence ledger and source links. Research agent may use authorized browser/search and Context7; never synthesize unverifiable citations. Add an export step for `PLANS.md`, task lists, GitHub issues if authorized, and a human approval gate.

**Done when** an agent cannot override a confirmed project decision without flagging it to the user and the plan links each major technical assumption to a verification task.

## Stage 3 — Storage Guardian production safety

Add native folder selection, secure bookmarks, strict allowlists, background preview scheduling, target Rclone/Restic onboarding and server health checks. Test all operations against temporary fixture roots, network failure, file-in-use, checksum mismatch, symlinks, hardlinks, destination collision and unexpected traversal. Perform a verified test restore and show a durable audit trail before enabling real captures.

**Done when** the Mac and server integration tests prove an archived capture can be restored byte-for-byte, while source changes, remote unavailability and unapproved deletion are always blocked.

## Stage 4 — Project tools and plugin ecosystem

Configure MCP by capability, not quantity. Godot editor/runtime tools, Serena and Context7, Blender, Xcode/clangd/pyright when relevant, Playwright for sites, including the Web Studio standalone design/implementation/independent-review workflow. See `docs/WEB_STUDIO.md`. Embed test recipes for Godot, JUCE, pluginval, auval, offline DSP regression fixtures and approved REAPER listening gates. Build shared, versioned skills with project-specific context; integrate plugin approvals and scans.

**Done when** any code agent can be assigned a scoped task and produce a test artifact that the user can inspect without manually reconstructing the environment.

## Stage 5 — Local models and quality evaluation

Add Ollama and optionally MLX provider management. Benchmark on 32 GB M1 Max with realistic context and background apps; record time, memory pressure, output quality and total model calls. Keep large agents for difficult work and local models for lightweight tagging, sorting suggestions and document condensation. Build a Roundtable evaluation set across real Publish Mode, Godot and commercial-product planning problems to measure whether extra agents actually improve outcomes.

**Done when** the dashboard exposes provider availability, cost/usage estimates, latency and model-specific limitations rather than asserting more agents are automatically better.

## Distribution

Once Mac QA passes: package as signed/notarized `.app` with login-item helper (optional), explicit permissions, settings backup/restore and simple updater. No automated irreversible maintenance during early releases.
