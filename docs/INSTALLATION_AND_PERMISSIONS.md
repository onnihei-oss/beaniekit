# First setup and permission checklist

This document distinguishes what is provided **in this ZIP** from what requires installation on **your Mac**. Start with the audit and verify each external integration before enabling it.

## 0. Unzip in a stable directory

Choose e.g. `~/Developer/BeanieKit`. In the app, open BeanieKit → Settings and select that extracted directory. Links made by `link_shared_skills.py` use this path; moving it later breaks the links until relinked.

## 1. Read-only audit, including the original Mac audit

```bash
cd ~/Developer/BeanieKit
bash scripts/mac-ai-workstation-audit.sh
python3 toolbox/audit.py --summary
python3 toolbox/audit.py --list-catalog
python3 -m unittest discover -s tests -v
```

These commands **do not install tools**. `toolbox/audit.py` checks command presence and conventional app paths, not active MCP/plugin state. Review output before sharing (path and model names may still be sensitive).

## 2. Link our custom skills to both agents (optional)

```bash
python3 scripts/link_shared_skills.py                   # Preview all links
python3 scripts/link_shared_skills.py --skills godot-gameplay,juce-dsp  # Preview subset
python3 scripts/link_shared_skills.py --apply            # APPROVED: creates missing links
```

This operation is limited to `~/.claude/skills/<name>` and `~/.agents/skills/<name>`; it **never overwrites** existing folders, files or symlinks. Inspect contents before opting in, and restart agent sessions to refresh discovery. The skills are ready to use after linking, but they don't provide MCP access by themselves.

## 3. Baseline CLIs

Review `docs/WORKSTATION_STACK.md` and use Homebrew or your chosen package manager. Do not paste install commands blindly; check what the audit found. A good baseline is Git, gh, rg, fd, uv, Node/npm/npx, just, jq, cmake, ninja, ast-grep, ffmpeg and sox. Add `rclone`/`restic` when you actually configure the server, and `ollama` when you're ready to test local models.

## 4. Claude Code plugins

In an authenticated Claude Code session, open `/plugin` or use `claude plugin list` for current state. Look at the approved marketplace for:

- Core: `clangd-lsp` (Publish Mode), `frontend-design` (Web Studio).
- Recommended: `claude-code-setup`, `claude-md-management`, `pr-review-toolkit`, `pyright-lsp`, `hookify`, `security-guidance`.
- Choose once: `context7` plugin *or* standalone Context7 MCP; Serena depending on tests; optional `swift-lsp` for the Mac app.
- Trial only: `superpowers` in an isolated worktree; review its automation hooks.

Use the marketplace browser to verify current plugin names, sources and installation instructions. Some plugins download binaries, register hooks or request permissions; audit these first. Listing a plugin in our catalog does not mean it has been installed.

## 5. Codex plugins

In Codex CLI, start `codex` and open `/plugins`. Consider `build-macos-apps`, `build-web-apps`, then `codex-security`. Add `openai-developers` only if working with OpenAI APIs. Trial `superpowers` separately from Claude's own copy so it does not impose conflicting global rules. We are deliberately **not installing build-ios-apps**.

## 6. MCPs (per agent, least privilege)

```bash
claude mcp list
codex mcp list
```

Start with **Context7** (if not provided by plugin), **existing Godot MCP**, **Playwright MCP** for websites, and **Serena** if it improves code navigation. Then consider **Blender MCP**, **Chrome DevTools MCP** and **Xcode MCP bridge** for native Mac work. Review each server's command, package source, environment, network access and permitted actions. MCP server names do not imply installation or live connectivity.

## 7. Local models, benchmark first

Optional Ollama model download examples, after confirming free SSD space:

```bash
ollama pull qwen3.5:9b
ollama pull gpt-oss:20b
ollama pull qwen3-embedding:0.6b
# later, if memory measurements justify it: ollama pull qwen3.8:27b
```

Test realistic contexts and latency with Godot/Blender/REAPER open. Do not replace your main cloud agents just because a local model launches. Avoid uncontrolled automatic pulls; large models consume meaningful internal SSD and unified memory.

## 8. Storage Guardian, backups and deletion

Configure Restic/Rclone only after verifying the actual server destination. Test restoring sample files **byte for byte**. Downloads moves do not save storage by themselves. Keep `prune-verified` dry-run and avoid automated deletion until the Mac/server restore and failure tests pass.

## 9. Real Mac acceptance checklist

- [ ] `swift build` or Xcode run succeeds locally; our CI environment can only syntax-parse the SwiftUI source.
- [ ] Claude and Codex authenticated; existing plugins inventoried manually.
- [ ] Shared skills linked without conflicts and discoverable in both agents.
- [ ] Godot MCP actually connects to your editor; REAPER + JUCE test recipes work.
- [ ] Web Studio Playwright/DevTools captures a real page at several viewport sizes.
- [ ] Local model benchmark recorded for the M1 Max and your active workload.
- [ ] Server archive restored successfully before authorizing any pruning.

## Security note

Never paste tokens or credential-containing MCP configuration into a shared audit. Always check plugin provenance, hooks and requested file/network access. Models must never approve their own elevated permissions.
