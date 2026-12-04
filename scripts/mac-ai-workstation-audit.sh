#!/usr/bin/env bash
# Read-only macOS AI developer environment audit.
# Does not install software, modify settings, access project files, or print secrets.
set -u
PRESENCE_ONLY=0
if [[ "${1:-}" == "--presence-only" ]]; then
  PRESENCE_ONLY=1
elif [[ $# -gt 0 ]]; then
  printf "Usage: bash scripts/mac-ai-workstation-audit.sh [--presence-only]\n" >&2
  exit 2
fi

section() { printf '\n== %s ==\n' "$1"; }

section 'Mac hardware and OS'
if command -v sw_vers >/dev/null 2>&1; then
  printf 'macOS: '; sw_vers -productVersion
else
  printf 'macOS: unavailable (this script is intended for macOS)\n'
fi
printf 'Architecture: '; uname -m
if command -v sysctl >/dev/null 2>&1; then
  mem_bytes=$(sysctl -n hw.memsize 2>/dev/null || printf '0')
  if [ "$mem_bytes" -gt 0 ] 2>/dev/null; then
    awk -v bytes="$mem_bytes" 'BEGIN {printf "Unified/system memory: %.0f GB\n", bytes / 1073741824}'
  fi
fi

section 'CLI availability (no installations performed)'
for tool in brew git gh claude codex node npm npx python3 uv uvx rg fd fzf jq just cmake ninja clang-format clangd pyright ast-grep sg ffmpeg sox ollama godot blender xcodebuild xcrun swift restic rclone docker pluginval auval; do
  if command -v "$tool" >/dev/null 2>&1; then
    printf '  [+] %s\n' "$tool"
  else
    printf '  [ ] %s\n' "$tool"
  fi
done

section 'Selected versions'
if [[ "$PRESENCE_ONLY" == 1 ]]; then
  printf 'Skipped: presence-only mode never launches provider/model CLIs.\n'
else
for tool in claude codex node python3 uv ollama; do
  if command -v "$tool" >/dev/null 2>&1; then
    case "$tool" in
      node) result=$(node --version 2>/dev/null) ;;
      *) result=$("$tool" --version 2>/dev/null | head -n 1) ;;
    esac
    printf '  %s: %s\n' "$tool" "${result:-unknown}"
  fi
done
if command -v xcodebuild >/dev/null 2>&1; then
  printf '  Xcode: '
  xcodebuild -version 2>/dev/null | tr '\n' ' ' || true
  printf '\n'
fi

fi

section 'App bundles (checks conventional /Applications only)'
for app in 'Godot.app' 'Blender.app' 'Xcode.app' 'REAPER.app' 'Logic Pro.app' 'Logic Pro Creator Studio.app' 'Ollama.app'; do
  if [ -d "/Applications/$app" ]; then
    printf '  [+] %s\n' "$app"
  else
    printf '  [ ] %s (may be installed elsewhere)\n' "$app"
  fi
done

section 'Agent config files (presence only; contents are not read)'
for file in "$HOME/.claude/CLAUDE.md" "$HOME/.claude/settings.json" "$HOME/.codex/AGENTS.md" "$HOME/.codex/config.toml"; do
  label=${file/#$HOME/\~}
  if [ -f "$file" ]; then
    printf '  [+] %s\n' "$label"
  else
    printf '  [ ] %s\n' "$label"
  fi
done

section 'Personal skill folder names'
for directory in "$HOME/.claude/skills" "$HOME/.agents/skills"; do
  label=${directory/#$HOME/\~}
  printf '  %s\n' "$label"
  if [ -d "$directory" ]; then
    found=0
    for skill in "$directory"/*; do
      if [ -d "$skill" ]; then
        printf '    - %s\n' "${skill##*/}"
        found=1
      fi
    done
    if [ "$found" -eq 0 ]; then printf '    (empty)\n'; fi
  else
    printf '    (not present)\n'
  fi
done

section 'Local Ollama models (model names only)'
if [[ "$PRESENCE_ONLY" == 1 ]]; then
  printf 'Skipped: no model-service connections in presence-only mode.\n'
elif command -v ollama >/dev/null 2>&1; then
  models=$(ollama list 2>/dev/null | awk 'NR > 1 {print $1}')
  if [ -n "$models" ]; then
    printf '%s\n' "$models"
  else
    printf '(no models reported or Ollama service not running)\n'
  fi
else
  printf '(Ollama CLI not found)\n'
fi

section 'Next steps'
printf '%s\n' 'This is an inventory, not a diagnostic verdict.'
printf '%s\n' 'If you share this report, check it first. No tokens, MCP URLs, source files, or usernames are intentionally printed.'
printf '%s\n' 'For MCP health, separately run: claude mcp list ; codex mcp list (REDACT tokens, paths and private URLs before sharing).'

section 'BeanieKit integration inventory'
printf '%s\n' 'Run python3 toolbox/audit.py for the complete tool, MCP, plugin and skill inventory.'
printf '%s\n' 'Run python3 scripts/link_shared_skills.py to PREVIEW links; --apply only when you approve.'
