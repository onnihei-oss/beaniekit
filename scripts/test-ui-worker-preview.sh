#!/usr/bin/env bash
# Launch the exact compiled candidate binary in an isolated native acceptance wrapper. No model calls.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$#" -ne 1 ]]; then echo 'Requires one generated UI worker candidate folder.' >&2; exit 2; fi
worker_preview_candidate="$1"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
worker_preview_work="$(mktemp -d /private/tmp/beaniekit-worker-preview.XXXXXX)"
beaniekit_run_work="$worker_preview_work"
trap beaniekit_ui_exit EXIT
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$worker_preview_work" --ui-worker-preview "$worker_preview_candidate"
xcodebuild -project "$worker_preview_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$worker_preview_work/DerivedData" -resultBundlePath "$worker_preview_work/WorkerPreview.xcresult" test
printf 'Compiled worker preview evidence: %s\n' "$worker_preview_work/WorkerPreview.xcresult"
