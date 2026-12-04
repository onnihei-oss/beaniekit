#!/usr/bin/env bash
# Separate fixed-response UI fixture. No real local or cloud model can be called by this transport.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
bash scripts/make-dev-app.sh
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
ui_work="$(mktemp -d /private/tmp/beaniekit-local-history.XXXXXX)"
beaniekit_run_work="$ui_work"
trap beaniekit_ui_exit EXIT
python3 -B - "$PWD" "$ui_work" <<'PY'
from pathlib import Path
import sys,shutil
repo,work=map(Path,sys.argv[1:]);sources=work/'fixture-sources';sources.mkdir()
for src in (repo/'macOS/BeanieKit').glob('*.swift'):shutil.copy2(src,sources/src.name)
# Use the accessor of the exact build linked below (.build/debug), not any other candidate build folder.
accessor=repo/'.build/debug/BeanieKit.build/DerivedSources/resource_bundle_accessor.swift'
if not accessor.is_file():raise SystemExit('Working-build resource accessor missing: run bash scripts/make-dev-app.sh')
shutil.copy2(accessor,sources/'resource_bundle_accessor.swift')
view=sources/'LocalAIView.swift';text=view.read_text()
needle='@StateObject private var local = LocalAIController()'
if text.count(needle)!=1:raise SystemExit('Cannot safely inject the fixed UI fixture transport')
view.write_text(text.replace(needle,'@StateObject private var local = LocalAIController(adapter: LocalAIAdapter(transport: LocalHistoryFixtureTransport()))'))
shutil.copy2(repo/'tests/NativeUI/LocalHistoryFixtureTransport.swift',sources/'LocalHistoryFixtureTransport.swift')
PY
mkdir -p .build/local-history-fixture
xcrun swiftc -parse-as-library -I .build/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    "$ui_work"/fixture-sources/*.swift .build/debug/BeanieKitCore.build/*.o \
    -o .build/local-history-fixture/BeanieKit -lsqlite3
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$ui_work" --local-history-fixture
xcrun swiftc -parse-as-library -I .build/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedSessions.swift .build/debug/BeanieKitCore.build/*.o \
    -o "$ui_work/seed-sessions" -lsqlite3
"$ui_work/seed-sessions" "$ui_work/xcode fixture workspace" "$PWD/qa/live-evidence/native-live-result.json"
xcodebuild -project "$ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$ui_work/DerivedData" \
    -resultBundlePath "$ui_work/NativeScreens.xcresult" test "$@"
printf 'Local history fixture evidence: %s\n' "$ui_work/NativeScreens.xcresult"
