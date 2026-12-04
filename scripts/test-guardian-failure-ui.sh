#!/usr/bin/env bash
# Generated sample folders only; separate candidate, provider calls blocked, no working app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --scratch-path .build/guardian-candidate --cache-path .build/guardian-candidate/cache \
    --config-path .build/guardian-candidate/config --security-path .build/guardian-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
failure_ui_work="$(mktemp -d /private/tmp/beaniekit-failure-ui.XXXXXX)"
beaniekit_run_work="$failure_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$failure_ui_work" --guardian-failure-fixture
xcrun swiftc -parse-as-library -I .build/guardian-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/guardian-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedGuardianFailures.swift .build/guardian-candidate/debug/BeanieKitCore.build/*.o \
    -o "$failure_ui_work/seed-failures" -lsqlite3
"$failure_ui_work/seed-failures" "$failure_ui_work/xcode fixture workspace" "$failure_ui_work/Archive plan sample data" \
    "$failure_ui_work/NativeScreenTests.swift" "$failure_ui_work/seed-receipt.json"
xcodebuild -project "$failure_ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$failure_ui_work/DerivedData" \
    -resultBundlePath "$failure_ui_work/GuardianFailureScreens.xcresult" test "$@"
printf 'Guardian failure UI evidence: %s\n' "$failure_ui_work/GuardianFailureScreens.xcresult"
