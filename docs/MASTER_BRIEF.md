# BeanieKit — authoritative master product brief

**Date:** 2026-10-23. **Owner:** The Bearded Beanie. **Project:** local-first macOS creative development workstation.

## One-sentence product

A **beautiful, native, practical Mac application** that lets an independent creator brainstorm with a real AI team, run Claude/Codex development workflows, manage tools/skills/MCP/local models, build and verify creative projects and websites, and keep a limited SSD clean by securely archiving old captures to a backup server.

## The real problem

The user works across complex creative and engineering workflows, and context is fragmented between CLI agents, MCP servers, model runtimes, Godot, Blender, REAPER/Logic, website projects, scripts, source repos, test captures and downloaded files. The Mac has **1 TB internal storage** and **32 GB unified memory**; game recordings and large media compete with model weights and dev assets. The user wants higher quality results, not just less clicking.

## Main use cases (ranked by product importance)

**A. The Roundtable — brainstorm with an actual multidisciplinary team.** Start a question; independent specialist agents generate *different* ideas, search sources when authorized, challenge each other and identify unverified assumptions; a facilitator makes 1–3 comparative proposals, with preserved dissent. The user branches/combine/rejects ideas visually, approves an approach, and turns it into an actionable plan and verified tasks. Modes: Spark (small), War Room (deep), Architecture Council, Red Team, Audio Lab, Game Studio, Product Studio and Web Council.

**B. Agent Studio — do real work, not pretend work.** Run authenticated Claude Code and Codex (separately or coordinated) with project-scoped access; show live status, prompts, tool calls, costs/limits, approvals, file diffs, test results, session exports, independently verified handoffs and Git worktree isolation. Agents never approve their own privileged actions. A browser/test agent can inspect actual outputs. Large-model escalation is prompted when genuinely helpful.

**C. Projects and memory.** Workspaces for Publish Mode, a game prototype, a private project, websites and BeanieKit itself; store decisions separately from hypotheses, source/asset references, tasks, user approvals, repo paths, build recipes and results. Don't fabricate paths, stages or abilities. Make progress durable between sessions without loading whole repositories into a giant context window.

**D. Toolbox.** Audit installed macOS tools, Claude/Codex skills and plugin state, MCP connections, Git, CLI build tools, Godot/Blender integrations, browser tools, local models and hardware pressure. Recommend only tools that solve a clear job. Catalogue 99 integration candidates and ship 21 portable local skills. External downloads/installations always require review and permission.

**E. Storage Guardian.** Smart downloads organizer, large/duplicate file review, game capture retention and automatic *proposal* engine. Archive captures to user-configured backup server, verify remote content and an actual restore, then suggest (not silently execute) local removal under explicit policy. Back up projects with versioned Restic repositories; archive media separately through Rclone. The app must clearly differentiate move, archive, backup, Trash, prune, and storage truly reclaimed. No hidden cleanup. Work even when AI models are unavailable.

**F. Web Studio.** High-quality website ideation, brand direction, copy grounded in real product details, clean implementation, screenshot comparison, mobile/tablet/desktop verification, Playwright interactions, a11y (axe), Lighthouse, SEO basics, deployment preview and human release approval. Avoid formulaic generic AI site design; no automatic React/Next choice. Publish Mode site and The Bearded Beanie portfolio are near-term proof points.

**G. Creative engineering workflows.** Godot gameplay/shaders/animation reviews and actual capture evidence; Blender scene/tools; JUCE/C++ audio DSP with repeatable tests, audio ML lab for breath detection, pluginval/auval + REAPER/Logic acceptance; game audio creation. These are *project-specific skills and tests*, not feature checkboxes.

**H. Local models.** Optional Ollama and MLX benchmarking on M1 Max 32 GB; model recommendations by task with RAM/SSD/cost tradeoffs. Smaller models for local tagging and summaries, cloud models for difficult architecture/reasoning; no automatic mass downloads or private document uploads.

## UX direction

- Native SwiftUI, macOS 14+ baseline initially; well-crafted typography, dense-but-legible panels, keyboard commands, dark/light, one central workspace.
- Creative-tool aesthetic, not enterprise SaaS dashboard; visual distinction, subtle warm/teal accents, no arbitrary decorative cards. Final art direction to be approved by owner.
- Sidebar: Overview, Roundtable, Projects, Agent Studio, Web Studio, Toolbox, Storage Guardian.
- Always distinguish **real / planned / unavailable** and **read-only preview / approved action / destructive action**.
- A small menubar companion may later show disk state, server reachability and run state, but must not have implied permissions.
- Roundtable: agent tiles with model/provider/status, independent idea cards, two-up compare, full debate, source citations/unknown, decision buttons, export tasks. Avoid token-heavy debates for trivial prompts.
- Guardian: disk space, proposed savings vs verified archivable vs actually reclaimed, per-policy preview, remote receipt, restore verification and audit log.

## User environment and constraints

- Main machine: M1 Max MacBook, **32 GB unified RAM, 1 TB SSD, 24-core GPU**. Optimize for memory coexistence with Godot/Blender/REAPER.
- Native Mac app, no iOS / an unrelated side project scope at all for now.
- Existing project work: **A game prototype** (Godot 3D winter combat/test lab), **A private project** (Godot adventure prototype), **Publish Mode** (JUCE C++ VST3/AU audio processing and breath detection), creator/plug-in/web product sites.
- Backup server exists, running Docker services; its address, credentials, protocol, free capacity, backup repository, retention, and intended archive folders are **unknown** and must be discovered with owner consent. No server deletion without separate approval.
- Agent CLI/IDE installations and existing Godot MCP must be audited on the actual Mac; don't overwrite any working setup.
- Price/cost sensitivity: favor existing Claude/Codex subscriptions/CLI initially and get agreement before adding per-request APIs or expensive calls.

## Principles that trump convenience

1. **No data loss.** Before deleting local-only data require allowlist, confirmed remote copy, checksum, restore test, grace period, stable source and user approval. Source repos and photo libraries remain protected.
2. **No fake evidence.** Tests, source claims, build statuses, costs, citations, screenshots and server syncs must be real and dated.
3. **No blind installation.** Plugins may introduce hooks, binaries and network permissions; review each source and scope before install.
4. **No agent groupthink.** Independent ideation and adversarial review, visible failure and disagreement.
5. **Local-first, privacy-by-default.** No upload without owner explicitly deciding what a provider may see.
6. **Do not overbuild.** First useful vertical slice and actual Mac builds take priority over decorative new screens or elaborate backend architecture.

## Version-1 acceptance (product, not this ZIP)

- Native `.app` builds and runs on owner's Mac, with working project selection, persisted settings, actual tool diagnostics and accurate status.
- Roundtable runs at least one genuine Claude and one Codex session with independent proposals, critique, failure handling, visible outputs and exportable decision briefs; costs/concurrency visible.
- Owner can approve a task plan and review diffs/tests from a scoped agent session (may initially open Terminal for action rather than full embedded chat).
- Guardian can dry-run Downloads sorting and captures, transfer a disposable fixture capture to the configured server, verify bytes, restore it, and block every unsafe deletion case; no automated real-file prune.
- Web Studio can test one actual site across at least three viewports with browser captures and a11y/perf findings, and present owner-reviewed design alternatives.
- At least one Godot smoke test and one JUCE/Publish Mode test recipe produce inspectable artifacts.
- Local-model benchmarks reflect actual M1 Max latency and memory pressure, not solely model marketing benchmarks.

## Excluded

No an unrelated side project/iOS app work; no crypto/investment workflows; no autonomous purchases; no unattended permanent deletion; no inventing GitHub/server accounts, keys or repo paths; no release signing/notarization until explicit go-ahead. This project is a local personal tool first, not an SaaS to sell.
