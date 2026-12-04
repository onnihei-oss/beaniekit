#!/usr/bin/env bash
# Generated-sample native acceptance. Separate candidate binary/workspace; no real providers or production app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --scratch-path .build/guardian-candidate --cache-path .build/guardian-candidate/cache \
    --config-path .build/guardian-candidate/config --security-path .build/guardian-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
lab_ui_work="$(mktemp -d /private/tmp/beaniekit-guardian-ui.XXXXXX)"
beaniekit_run_work="$lab_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$lab_ui_work" --guardian-lab-fixture
xcodebuild -project "$lab_ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$lab_ui_work/DerivedData" \
    -resultBundlePath "$lab_ui_work/GuardianScreens.xcresult" test "$@"
printf 'Guardian UI evidence: %s\n' "$lab_ui_work/GuardianScreens.xcresult"
