# Tool, skill, plugin, MCP and local AI integration strategy

**Canonical candidate data:** `configs/integrations.json` (99 entries), `configs/project_profiles.json` and `docs/WORKSTATION_STACK.md`. Entries are proposals, **not installation assertions**. Verify current versions, commands, official repositories and pricing on the Mac before implementing.

## Baseline CLI (audit then fill gaps)

`git`, `gh`, `ripgrep`, `fd`, `fzf`, `jq`, `just`, `uv/uvx`, Python, `node/npm/npx`, `cmake`, `ninja`, `ast-grep`, `ffmpeg`, `sox`, Xcode/Swift, `clangd`, Godot, Blender, `pluginval`, `auval`, `restic`, `rclone` and `ollama`. Do **not** bulk-install blindly; several may already be available in apps, Xcode or project-specific toolchains.

## Agents

- **Claude Code:** implementation, creative exploration, game and web design; evaluate available frontend, diagnostics, review, setup and hook/security plugins.
- **Codex:** independent implementation, review, native Mac work, complex engineering and project testing. Verify current plugin or skills mechanism in the installed build.
- **Ollama/MLX:** optional, explicitly benchmarked helper; not automatically assigned to complex architecture tasks.

## High-value MCPs

1. Context7 *or* equivalent documentation plugin — current docs and examples.
2. Existing Godot MCP — runtime/scene/editor features must be audited and verified against the user's actual Godot version.
3. Serena — semantic code intelligence if it measurably improves navigation and does not duplicate language servers.
4. Playwright MCP — browser checks and screenshot evidence.
5. Blender MCP — 3D scene workflows after evaluating permissions.
6. Chrome DevTools MCP — optional deeper web diagnostics.
7. Xcode native MCP bridge if available and compatible with current Xcode/toolchain.
8. GitHub MCP only if `gh` cannot cover the authorized use case.

## Plugin shortlist

Claude: `frontend-design`, `clangd-lsp`, `pyright-lsp`, `claude-code-setup`, `claude-md-management`, `pr-review-toolkit`, `context7`, `hookify`, `security-guidance`, optionally `serena`. Codex: current Mac- and web-building helpers, `codex-security`, structured planning `superpowers` (separate-worktree trial only), OpenAI developer helper as needed. **Names and availability must be checked in current official plugin directories**; the catalog is not an installer manifest.

## Project presets

- **A game prototype / a private project:** Godot, Blender, rg/ast-grep, shaders, sound design, physics/animation capture, game-specific skills, design council.
- **Publish Mode:** C++/JUCE, clangd, CMake/Ninja, ffmpeg/sox, audio ML evaluation, pluginval/auval, REAPER/Logic, release gates.
- **Web Studio:** frontend-design, browser, axe, Lighthouse, SEO/content, visual review.
- **BeanieKit:** SwiftUI, Xcode, code review, deterministic file safety, agent orchestration.

## Skill deployment

The 21 `SKILL.md` directories are **included** but do not alter user settings until optional `python3 scripts/link_shared_skills.py --apply`. The default command *only previews*. Existing target folders are protected against overwrites. Avoid loading all skills for every request; select a few relevant ones per project/task.

## Local model strategy on M1 Max 32 GB

Test small assistant and embedding models first, measure real RAM and context limits. Candidate names in catalog are *candidates* (e.g. Qwen and GPT-OSS sizes), not guaranteed pullability on every Ollama version. Use verified model tags in installed Ollama. Measure: latency until first token, tokens/s, peak memory pressure, context quality, battery/heat, coexistence with Godot/Blender, filesystem footprint. Disable large automatic downloads and support deleting local model weights only as an owner-approved model-management operation.

## Audit and permission checklist for any new plugin/MCP

- Official upstream repository or vetted source; pinned release/commit where practical.
- List executable hooks, postinstall actions, network endpoints, secrets requested, host filesystem permissions and update mechanism.
- Try in a throwaway project/worktree before main repositories.
- Enable per-project rather than globally where possible.
- Provide a clean rollback/removal route and record working version/last check.
