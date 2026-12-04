#!/usr/bin/env bash
# Safe repo-only validation: no installs, model calls, server access or file cleanup.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"
export PYTHONDONTWRITEBYTECODE=1

echo '== BeanieKit preflight (read only) =='
python3 -B scripts/preflight.py

echo '== Package manifest matches tracked files =='
python3 -B scripts/update_package_manifest.py --check

echo '== Python tests (temporary fixture directories only) =='
python3 -B -m unittest discover -s tests -v

echo '== Shell script syntax (every scripts/*.sh) =='
for script in scripts/*.sh; do
  bash -n "$script"
done
echo "bash -n: PASS ($(ls scripts/*.sh | wc -l | tr -d ' ') scripts)"

echo '== Swift source parsing (syntax ONLY; NOT a macOS build) =='
if command -v swiftc >/dev/null 2>&1; then
  for source in macOS/BeanieKit/*.swift Sources/BeanieKitCore/*.swift tests/BeanieKitCoreTests/*.swift; do
    swiftc -frontend -parse "$source"
  done
  echo 'Swift parser: PASS (no SwiftUI linking, typechecking or native run)'
else
  echo 'Swift parser: SKIPPED (swiftc not available)'
fi

echo '== Result =='
echo 'Read-only project checks complete. Run bash scripts/build-mac.sh test and bash scripts/build-mac.sh run on macOS for native acceptance.'
