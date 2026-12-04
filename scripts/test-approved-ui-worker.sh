#!/usr/bin/env bash
# Explicit owner authorization only: one exact Codex subscription design call plus local build/preview.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != "--approve-one-ui-worker-call" || "$#" -ne 3 ]]; then
    echo 'Requires --approve-one-ui-worker-call EXACT_CACHED_MODEL EXISTING_CODEX_EXECUTABLE' >&2; exit 2
fi
worker_trial_model="$2"
worker_trial_codex="$3"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --scratch-path .build/ui-worker-candidate --cache-path .build/ui-worker-candidate/cache \
    --config-path .build/ui-worker-candidate/config --security-path .build/ui-worker-candidate/security --disable-keychain --disable-netrc
worker_trial_work="$(mktemp -d /private/tmp/beaniekit-ui-worker-trial.XXXXXX)"
python3 -B tests/NativeUI/prepare_ui_worker.py --repo "$PWD" --work "$worker_trial_work"
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$worker_trial_work" --approve-ui-worker-trial
python3 -B tests/NativeUI/prepare_approved_ui_worker.py --repo "$PWD" --work "$worker_trial_work" --model "$worker_trial_model" --codex "$worker_trial_codex"
xcrun swiftc -parse-as-library -I .build/ui-worker-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap -module-cache-path .build/ui-worker-candidate/ModuleCache \
    -target "$(uname -m)-apple-macos14.0" tests/NativeUI/SeedUIWorkerTrial.swift .build/ui-worker-candidate/debug/BeanieKitCore.build/*.o \
    -o "$worker_trial_work/seed-worker-scope" -lsqlite3
"$worker_trial_work/seed-worker-scope" "$worker_trial_work/xcode fixture workspace" "$worker_trial_model" "$worker_trial_codex"
mkdir -p .build/ui-worker-fixture
xcrun swiftc -parse-as-library -I .build/ui-worker-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap -module-cache-path .build/ui-worker-candidate/ModuleCache \
    -target "$(uname -m)-apple-macos14.0" "$worker_trial_work"/fixture-sources/*.swift .build/ui-worker-candidate/debug/BeanieKitCore.build/*.o \
    -o .build/ui-worker-fixture/BeanieKit -lsqlite3
xcodebuild -project "$worker_trial_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$worker_trial_work/DerivedData" -resultBundlePath "$worker_trial_work/WorkerTrialScreens.xcresult" test
printf 'Approved UI worker evidence: %s\n' "$worker_trial_work/WorkerTrialScreens.xcresult"
