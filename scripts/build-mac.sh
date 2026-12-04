#!/usr/bin/env bash
# Local build/test helper. Never changes xcode-select or installs dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
# BEANIEKIT_SCRATCH selects another build folder, e.g. when .build holds a stale module cache.
scratch="${BEANIEKIT_SCRATCH:-.build}"
mkdir -p "$scratch"
export CLANG_MODULE_CACHE_PATH="$PWD/$scratch/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/$scratch/ModuleCache"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
mode="${1:-build}"
if [[ "$mode" != build && "$mode" != test && "$mode" != run ]]; then
    printf 'Usage: bash scripts/build-mac.sh [build|test|run]\n' >&2
    exit 2
fi
# Nested SwiftPM manifest sandboxing is retained by default. In a restricted
# executor that cannot start sandbox-exec, opt out for this dependency-free repo:
swift_args=("$mode" "${@:2}")
if [[ "${BEANIEKIT_SWIFTPM_NO_NESTED_SANDBOX:-0}" == 1 ]]; then swift_args+=(--disable-sandbox); fi
export BEANIEKIT_ROOT="$PWD"
swift "${swift_args[@]}" --scratch-path "$scratch" --cache-path "$scratch/cache" --config-path "$scratch/config" --security-path "$scratch/security" --disable-keychain --disable-netrc
