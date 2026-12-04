#!/usr/bin/env bash
# Builds the release app from this checkout and installs it to ~/Applications/BeanieKit.app.
#   bash scripts/install-app.sh            build and install
#   bash scripts/install-app.sh --dry-run  print the steps without doing any of them
# Run it from the main checkout only: the app records the checkout it was built from (BKWorkspaceRoot),
# and a worktree under .claude/worktrees/ is temporary. An existing installed copy is moved to the Trash with
# Finder, never removed with rm. Not a notarized release.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

dry=0
case "${1:-}" in
  "") ;;
  --dry-run) dry=1 ;;
  *) printf 'Usage: bash scripts/install-app.sh [--dry-run]\n' >&2; exit 2 ;;
esac

# A linked worktree has a .git file (a main checkout has a .git directory), so this holds wherever the worktree lives.
if [[ "$repo" == *"/.claude/worktrees/"* || -f "$repo/.git" ]]; then
  printf 'Refusing to install from a worktree (%s).\nRun this from the main checkout.\n' "$repo" >&2
  exit 1
fi

built="$repo/.build/BeanieKit.app"
dest_dir="$HOME/Applications"
dest="$dest_dir/BeanieKit.app"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' macOS/BeanieKit-DevInfo.plist)"

step() { printf '%s\n' "$*"; }
run() { if [ "$dry" = 1 ]; then printf '  (dry run) %s\n' "$*"; else "$@"; fi; }

is_running() { [ "$(osascript -e "application id \"$bundle_id\" is running" 2>/dev/null || echo false)" = true ]; }

step "1. Build the release app: bash scripts/make-dev-app.sh release"
run bash scripts/make-dev-app.sh release

step "1b. Verify the new bundle's signature before touching the installed app: codesign --verify --deep --strict"
run codesign --verify --deep --strict "$built"

step "2. Quit a running BeanieKit politely ($bundle_id)"
if [ "$dry" = 1 ]; then
  printf '  (dry run) osascript -e '"'"'tell application id "%s" to quit'"'"', then wait up to 30 s\n' "$bundle_id"
elif is_running; then
  osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null
  waited=0
  while is_running; do
    if [ "$waited" -ge 30 ]; then
      printf 'BeanieKit is still running after 30 s (it may be asking to save). Quit it, then run this again.\n' >&2
      exit 1
    fi
    sleep 1; waited=$((waited + 1))
  done
else
  printf '  not running\n'
fi

step "3. Create $dest_dir if missing"
run mkdir -p "$dest_dir"

step "4. Move a previous $dest to the Trash (Finder; never rm)"
if [ "$dry" = 1 ]; then
  printf '  (dry run) osascript -e '"'"'tell application "Finder" to delete POSIX file "%s"'"'"' if it exists\n' "$dest"
elif [ -e "$dest" ]; then
  osascript -e "tell application \"Finder\" to delete POSIX file \"$dest\"" >/dev/null
  if [ -e "$dest" ]; then
    printf 'The previous copy is still at %s; not installing over it.\n' "$dest" >&2
    exit 1
  fi
else
  printf '  no previous copy\n'
fi

step "5. Copy $built to $dest with ditto"
run ditto "$built" "$dest"

step "6. Verify the installed copy's signature: codesign --verify --deep --strict"
run codesign --verify --deep --strict "$dest"

step "7. Print the installed version"
if [ "$dry" = 1 ]; then
  printf '  (dry run) read CFBundleShortVersionString from %s/Contents/Info.plist\n' "$dest"
else
  printf 'Installed BeanieKit %s at %s\n' "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$dest/Contents/Info.plist")" "$dest"
  printf 'Checkout recorded in the app: %s\n' "$repo"
fi
