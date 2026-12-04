# Current technical references to validate at implementation time

Technical interfaces and plugin names change rapidly. Check live upstream documentation before writing production adapter or installation code; this is a reference list, not an assertion that any service or plugin is installed or licensed.

- **Codex:** https://developers.openai.com/codex/ — CLI, agent skills, AGENTS.md, app-server integration and developer setup.
- **OpenAI plugin architecture and skills:** https://developers.openai.com/plugins/ ; https://developers.openai.com/plugins/concepts/skills ; https://developers.openai.com/plugins/build/plugins
- **Claude Code:** https://code.claude.com/docs/ ; https://code.claude.com/docs/en/agent-sdk/overview ; official plugin marketplace from Claude Code.
- **Anthropic skill library:** https://github.com/anthropics/skills
- **SwiftUI and macOS file sandboxing:** https://developer.apple.com/documentation/swiftui/ ; https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox
- **Rclone documentation and checks:** https://rclone.org/docs/ ; https://rclone.org/commands/rclone_check/
- **Restic backup/check/restore:** https://restic.readthedocs.io/ ; https://restic.net/
- **Model Context Protocol:** https://modelcontextprotocol.io/
- **Serena:** https://github.com/oraios/serena
- **Context7:** https://github.com/upstash/context7
- **Playwright MCP:** https://github.com/microsoft/playwright-mcp
- **Browser testing:** https://playwright.dev/ ; https://github.com/GoogleChrome/lighthouse-ci ; https://github.com/dequelabs/axe-core-npm
- **Godot:** https://docs.godotengine.org/ ; **Blender:** https://docs.blender.org/
- **JUCE:** https://docs.juce.com/ ; **pluginval:** https://github.com/Tracktion/pluginval
- **Ollama:** https://docs.ollama.com/ ; **MLX:** https://github.com/ml-explore/mlx
- **Vercel agent skills:** https://github.com/vercel-labs/agent-skills

The previous curated integration list is in `docs/WORKSTATION_STACK.md` and `configs/integrations.json`. Some model tags and plugin names may be experimental, renamed or unavailable on the owner's installed versions. Do not use these links as proof of current installation.
