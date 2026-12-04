#!/usr/bin/env bash
# Generated sample folders only; separate candidate, provider calls blocked, no working app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --scratch-path .build/guardian-candidate --cache-path .build/guardian-candidate/cache \
    --config-path .build/guardian-candidate/config --security-path .build/guardian-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
restore_ui_work="$(mktemp -d /private/tmp/beaniekit-restore-ui.XXXXXX)"
beaniekit_run_work="$restore_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$restore_ui_work" --guardian-restore-fixture
xcrun swiftc -parse-as-library -I .build/guardian-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/guardian-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedGuardianRestores.swift .build/guardian-candidate/debug/BeanieKitCore.build/*.o \
    -o "$restore_ui_work/seed-restores" -lsqlite3
"$restore_ui_work/seed-restores" "$restore_ui_work/xcode fixture workspace" "$restore_ui_work/Archive plan sample data" \
    "$restore_ui_work/NativeScreenTests.swift" "$restore_ui_work/seed-receipt.json"
xcodebuild -project "$restore_ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$restore_ui_work/DerivedData" \
    -resultBundlePath "$restore_ui_work/GuardianRestoreScreens.xcresult" test "$@"
printf 'Guardian restore UI evidence: %s\n' "$restore_ui_work/GuardianRestoreScreens.xcresult"
