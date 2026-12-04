---
name: agent-tool-security
description: Review permissions, dependencies and installation risks for agents, MCPs and plugins.
---

# Agent Tool Security

- Evaluate the plugin's publisher, source, license, bundled hooks, child processes, env access and network endpoints.
- Check overlap with existing CLI/LSP/MCP tools to avoid redundant maintenance and context usage.
- Default to read-only least-privilege access, isolated worktrees and deliberate authentication.
- Inspect source before enabling third-party hooks or MCPs; flag any credential exfiltration risk.
- Never claim installation or an audit passed based solely on a catalog entry.
