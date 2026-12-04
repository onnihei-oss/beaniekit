# BeanieKit Workstation Stack · project launch v1.0

Inventory: **99 entries**, including **21 included custom skills**. This is a **catalog and readiness checklist**, not an assertion that plugins/models/MCP servers are installed.

Designed for a **32 GB M1 Max Mac**, projects **A game prototype**, **A private project**, **Publish Mode**, **Web Studio**, and **BeanieKit**. iOS/an unrelated side project is intentionally out of scope.

## Status terms

- **Bundled / ready to link:** SKILL.md source is in this ZIP. No agent configuration changes made.
- **Found on PATH / standard app folder:** read-only checks can confirm an executable/app at a conventional location, but not fitness or permission.
- **Not verified:** external plugins, MCPs, or model downloads require a live per-agent audit on your Mac.
- **Core / recommended / optional / conditional / experimental:** relative priority, not installation state.

## Catalog

### Primary agents (2)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [Claude Code](https://code.claude.com/docs/) | core | Primary implementation and creative engineering agent |
| [Codex CLI](https://developers.openai.com/codex/) | core | Independent technical agent, implementation and review |


### CLI and build tools (32)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [Homebrew](https://brew.sh/) | recommended | macOS developer package manager |
| [Git](https://git-scm.com/) | core | Version control |
| [Git LFS](https://git-lfs.com/) | recommended | Large assets in repositories |
| [GitHub CLI](https://cli.github.com/) | core | GitHub repository and PR operations |
| [ripgrep](https://github.com/BurntSushi/ripgrep) | core | Fast code search |
| [fd](https://github.com/sharkdp/fd) | recommended | Fast path search |
| [fzf](https://github.com/junegunn/fzf) | recommended | Fuzzy interactive terminal search |
| [jq](https://jqlang.github.io/jq/) | recommended | JSON processing |
| [just](https://github.com/casey/just) | recommended | Project build and test recipes |
| [uv](https://docs.astral.sh/uv/) | core | Fast isolated Python projects and tools |
| [uvx](https://docs.astral.sh/uv/) | recommended | Run isolated Python tools |
| [Python 3](https://www.python.org/) | core | ML datasets, evaluation and orchestration |
| [Node.js](https://nodejs.org/) | core | JavaScript tooling and MCP hosts |
| [npm](https://docs.npmjs.com/) | recommended | Node dependency manager |
| [npx](https://docs.npmjs.com/) | recommended | Execute package CLIs |
| [CMake](https://cmake.org/) | core | C++ JUCE builds |
| [Ninja](https://ninja-build.org/) | core | Fast C++ build system |
| [ast-grep](https://ast-grep.github.io/) | recommended | Structural code searching |
| [ffmpeg](https://ffmpeg.org/) | core | Audio/video processing |
| [SoX](https://sox.sourceforge.net/) | recommended | Audio processing and statistics |
| [Swift](https://swift.org/) | recommended | BeanieKit macOS code compilation |
| [Xcode](https://developer.apple.com/xcode/) | recommended | Native Mac app builds and validation |
| [clangd](https://clangd.llvm.org/) | recommended | C++ language server |
| [pyright](https://github.com/microsoft/pyright) | recommended | Python language server |
| [Godot CLI](https://godotengine.org/) | core | Headless project validation |
| [Blender CLI](https://www.blender.org/) | core | Scriptable content and render jobs |
| [Restic](https://restic.net/) | core | Encrypted versioned project backups |
| [Rclone](https://rclone.org/) | core | Remote server capture archiving |
| [Docker](https://www.docker.com/) | recommended | Local/server infrastructure |
| [pluginval](https://github.com/Tracktion/pluginval) | recommended | VST3 validation |
| [auval](https://developer.apple.com/) | recommended | AU validation on supported Macs |
| [Ollama](https://ollama.com/) | core | Local model runtime |


### Mac applications (6)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [Godot Editor](https://godotengine.org/) | core | Scene editing, animation, shaders and runtime QA |
| [Blender](https://www.blender.org/) | core | 3D modeling, rigs and animation |
| [REAPER](https://www.reaper.fm/) | core | VST3 host acceptance and listening tests |
| [Logic Pro](https://www.apple.com/logic-pro/) | recommended | AU host acceptance on macOS |
| [Xcode app](https://developer.apple.com/xcode/) | core | Build the native BeanieKit app |
| [Ollama app](https://ollama.com/) | recommended | Local AI server / desktop runtime |


### MCP integrations (9)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [Context7](https://github.com/upstash/context7) | core | documentation lookup for current library/API versions |
| [Serena](https://github.com/oraios/serena) | recommended | Semantic symbols, references and targeted code editing |
| [Playwright MCP](https://github.com/microsoft/playwright-mcp) | core | Browser interaction, screenshots and responsive tests |
| [Godot MCP](https://modelcontextprotocol.io/) | core | Live Godot scene/editor interaction; preserve existing setup |
| [Blender MCP](https://github.com/ahujasid/blender-mcp) | recommended | Blender scene and modeling automation; select audited implementation |
| [Xcode MCP bridge](https://developer.apple.com/documentation/xcode/) | recommended | Native Mac app Xcode support subject to installed Xcode features |
| [Chrome DevTools MCP](https://github.com/ChromeDevTools/chrome-devtools-mcp) | recommended | Browser diagnostics, performance and network traces |
| [Next.js DevTools MCP](https://github.com/vercel/next-devtools-mcp) | conditional | Next.js-specific live introspection only for compatible projects |
| [GitHub MCP](https://github.com/github/github-mcp-server) | optional | Repository tools if native gh CLI is insufficient |


### Claude Code plugins (12)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [claude-code-setup](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/claude-code-setup) | recommended | Recommends initial project configuration |
| [clangd-lsp](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/clangd-lsp) | core | C++ LSP for Publish Mode |
| [claude-md-management](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/claude-md-management) | recommended | Keep Claude project context and session learnings current |
| [pr-review-toolkit](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/pr-review-toolkit) | recommended | Review PRs, errors and quality of tests |
| [context7](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/context7) | recommended | Current documentation as packaged Claude plugin; do not duplicate MCP |
| [pyright-lsp](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/pyright-lsp) | recommended | Python diagnostics for audio ML tooling |
| [hookify](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/hookify) | recommended | Pattern-based guardrails and review hooks |
| [security-guidance](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/security-guidance) | recommended | Additional warnings and code security checks |
| [swift-lsp](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/swift-lsp) | conditional | Swift navigation for BeanieKit native Mac app |
| [serena](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/serena) | conditional | Use only if semantic navigation improves over LSP |
| [frontend-design](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/frontend-design) | core | Distinctive visual design direction for sites |
| [superpowers](https://github.com/obra/superpowers) | experimental | Opinionated planning, TDD and review workflow; trial in isolated branch |


### Codex plugins (5)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [build-web-apps](https://github.com/openai/plugins/tree/main/plugins/build-web-apps) | core | Frontend design, implementation and visual verification |
| [codex-security](https://github.com/openai/plugins/tree/main/plugins/codex-security) | recommended | Independent security scanning and patch risk |
| [superpowers](https://github.com/obra/superpowers) | experimental | Optional structured test/plan/review workflow |
| [build-macos-apps](https://github.com/openai/plugins/tree/main/plugins/build-macos-apps) | core | Native SwiftUI macOS app engineering |
| [openai-developers](https://github.com/openai/plugins/tree/main/plugins/openai-developers) | optional | OpenAI API and agent integration when needed |


### External skills to consider (4)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [Vercel web-design-guidelines](https://github.com/vercel-labs/agent-skills/tree/main/skills/web-design-guidelines) | core | Independent UI/UX and accessibility review |
| [Vercel react-best-practices](https://github.com/vercel-labs/agent-skills/tree/main/skills/react-best-practices) | conditional | React/Next.js performance guidance only when relevant |
| [Anthropic skill-creator](https://github.com/anthropics/skills) | recommended | Improve and evaluate our own shared skills |
| [Codex plugin and skill authoring](https://developers.openai.com/plugins/concepts/skills) | recommended | Codex portable agent skill/plugin guidance |


### Custom skills included in BeanieKit (21)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [agent-tool-security](skills/agent-tool-security/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [audio-ml-lab](skills/audio-ml-lab/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [game-audio-design](skills/game-audio-design/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [godot-gameplay](skills/godot-gameplay/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [godot-visual-review](skills/godot-visual-review/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [juce-dsp](skills/juce-dsp/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [local-model-evaluation](skills/local-model-evaluation/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [macos-swiftui-app](skills/macos-swiftui-app/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [plan-implement-verify](skills/plan-implement-verify/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [plugin-release](skills/plugin-release/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [project-memory](skills/project-memory/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [review-and-handoff](skills/review-and-handoff/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [roundtable-facilitator](skills/roundtable-facilitator/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [storage-guardian](skills/storage-guardian/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [web-accessibility-performance](skills/web-accessibility-performance/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [web-art-direction](skills/web-art-direction/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [web-discovery](skills/web-discovery/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [web-implementation](skills/web-implementation/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [web-release](skills/web-release/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [web-visual-review](skills/web-visual-review/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |
| [website-delivery-council](skills/website-delivery-council/SKILL.md) | core | Custom BeanieKit skill, available for linking to both Claude Code and Codex |


### Specialized testing and runtime tools (4)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [Lighthouse CI](https://github.com/GoogleChrome/lighthouse-ci) | recommended | Real website quality/performance budgets |
| [axe-core Playwright](https://github.com/dequelabs/axe-core-npm) | recommended | Automated website accessibility regression checks |
| [Playwright Test](https://playwright.dev/) | core | Repeatable page and responsive browser tests |
| [MLX](https://github.com/ml-explore/mlx) | optional | Apple Silicon local inference benchmarking |


### Local models to benchmark (4)

| Integration | Priority | Purpose / review notes |
|---|---|---|
| [qwen3.5:9b](https://ollama.com/library/qwen3.5) | core | Low-footprint local helper and visual/text tasks |
| [gpt-oss:20b](https://ollama.com/library/gpt-oss) | recommended | Local reasoning and coding evaluation |
| [qwen3.8:27b](https://ollama.com/library/qwen3.8) | experimental | Higher-quality local reasoning with memory pressure caveat |
| [qwen3-embedding:0.6b](https://ollama.com/library/qwen3-embedding) | recommended | Fast local document/project memory embeddings |


## Avoid tool duplication

- Context7: use either the plugin or the standalone MCP per agent until there is a reason for both.
- clangd + Serena: compare navigation usefulness before enabling both globally.
- Playwright: start with one browser session controller. Add Chrome DevTools MCP when deep tracing is needed.
- GitHub CLI already covers many repo actions; GitHub MCP is optional.
- Superpowers: test in a separate worktree; it is opinionated and can slow exploratory visual work.
- Local large models: benchmark alongside Godot/Blender/REAPER before treating them as reliable daily helpers.

## Project profiles

Use `configs/project_profiles.json` to select a **reviewed subset** per project. This is descriptive configuration only; no access control or automatic connection is implemented.

## Owner approval

No scripts in the Toolbox automatically install external code, change secrets, enable MCP servers, download models, deploy sites or delete files. Inspect dependency manifests, permissions and hook scripts before installation.
