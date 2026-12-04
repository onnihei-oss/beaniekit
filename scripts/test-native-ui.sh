#!/usr/bin/env bash
# Local Xcode screen tests. Providers are /usr/bin/false; no model/network calls.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
bash scripts/make-dev-app.sh
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
ui_work="$(mktemp -d /private/tmp/beaniekit-ui.XXXXXX)"
beaniekit_run_work="$ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$ui_work"
xcrun swiftc -parse-as-library -I .build/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedSessions.swift .build/debug/BeanieKitCore.build/*.o \
    -o "$ui_work/seed-sessions" -lsqlite3
"$ui_work/seed-sessions" "$ui_work/xcode fixture workspace" "$PWD/qa/live-evidence/native-live-result.json"
xcodebuild -project "$ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$ui_work/DerivedData" \
    -resultBundlePath "$ui_work/NativeScreens.xcresult" test "$@"
printf 'UI test evidence: %s\n' "$ui_work/NativeScreens.xcresult"
