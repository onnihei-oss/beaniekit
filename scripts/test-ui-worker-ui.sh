#!/usr/bin/env bash
# Fixed response only. Actual isolated compilation; never the working app or a provider.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --scratch-path .build/ui-worker-candidate --cache-path .build/ui-worker-candidate/cache \
    --config-path .build/ui-worker-candidate/config --security-path .build/ui-worker-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
worker_ui_work="$(mktemp -d /private/tmp/beaniekit-ui-worker.XXXXXX)"
beaniekit_run_work="$worker_ui_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/prepare_ui_worker.py --repo "$PWD" --work "$worker_ui_work"
mkdir -p .build/ui-worker-fixture
xcrun swiftc -parse-as-library -I .build/ui-worker-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/ui-worker-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    "$worker_ui_work"/fixture-sources/*.swift .build/ui-worker-candidate/debug/BeanieKitCore.build/*.o \
    -o .build/ui-worker-fixture/BeanieKit -lsqlite3
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$worker_ui_work" --ui-worker-fixture
xcodebuild -project "$worker_ui_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$worker_ui_work/DerivedData" -resultBundlePath "$worker_ui_work/WorkerScreens.xcresult" test "$@"
printf 'UI worker evidence: %s\n' "$worker_ui_work/WorkerScreens.xcresult"
