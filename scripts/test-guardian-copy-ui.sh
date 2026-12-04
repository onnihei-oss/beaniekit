#!/usr/bin/env bash
# Generated sample folders only; separate candidate, provider calls blocked, no working app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --scratch-path .build/guardian-candidate --cache-path .build/guardian-candidate/cache \
    --config-path .build/guardian-candidate/config --security-path .build/guardian-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
copy_ui_work="$(mktemp -d /private/tmp/beaniekit-copy-ui.XXXXXX)"
beaniekit_run_work="$copy_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$copy_ui_work" --guardian-copy-fixture
xcrun swiftc -parse-as-library -I .build/guardian-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/guardian-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedGuardianCopies.swift .build/guardian-candidate/debug/BeanieKitCore.build/*.o \
    -o "$copy_ui_work/seed-copies" -lsqlite3
"$copy_ui_work/seed-copies" "$copy_ui_work/xcode fixture workspace" "$copy_ui_work/Archive plan sample data" \
    "$copy_ui_work/NativeScreenTests.swift" "$copy_ui_work/seed-receipt.json"
xcodebuild -project "$copy_ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$copy_ui_work/DerivedData" \
    -resultBundlePath "$copy_ui_work/GuardianCopyScreens.xcresult" test "$@"
printf 'Guardian copy UI evidence: %s\n' "$copy_ui_work/GuardianCopyScreens.xcresult"
