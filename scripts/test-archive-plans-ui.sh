#!/usr/bin/env bash
# Native saved previews in generated folders. No provider calls, personal data or app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --scratch-path .build/guardian-candidate --cache-path .build/guardian-candidate/cache \
    --config-path .build/guardian-candidate/config --security-path .build/guardian-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
plan_ui_work="$(mktemp -d /private/tmp/beaniekit-plans-ui.XXXXXX)"
beaniekit_run_work="$plan_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$plan_ui_work" --archive-plans-fixture
xcrun swiftc -parse-as-library -I .build/guardian-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/guardian-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedArchivePlans.swift .build/guardian-candidate/debug/BeanieKitCore.build/*.o \
    -o "$plan_ui_work/seed-archive-plans" -lsqlite3
"$plan_ui_work/seed-archive-plans" "$plan_ui_work/xcode fixture workspace" "$plan_ui_work/Archive plan sample data" \
    "$plan_ui_work/NativeScreenTests.swift" "$plan_ui_work/seed-receipt.json"
xcodebuild -project "$plan_ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$plan_ui_work/DerivedData" \
    -resultBundlePath "$plan_ui_work/ArchivePlanScreens.xcresult" test "$@"
printf 'Archive plan UI evidence: %s\n' "$plan_ui_work/ArchivePlanScreens.xcresult"
