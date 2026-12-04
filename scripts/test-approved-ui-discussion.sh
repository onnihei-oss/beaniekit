#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != --approve-ui-discussion-trial || $# != 1 ]]; then
  echo 'Requires explicit approval for one 8-call UI/Butler discussion: Claude first, installed Qwen and existing Codex login; 45s/turn, 240s total, 100k reported tokens; no retries, fallback, API keys, downloads or global changes.'
  exit 2
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --scratch-path .build/discussion-candidate --cache-path .build/discussion-candidate/cache --config-path .build/discussion-candidate/config --security-path .build/discussion-candidate/security --disable-keychain --disable-netrc
trial_dir="$(mktemp -d /private/tmp/beaniekit-ui-discussion.XXXXXX)"
python3 -B tests/NativeUI/prepare_ui_discussion.py --repo "$PWD" --work "$trial_dir" --approve-ui-discussion-trial
xcodebuild -project "$trial_dir/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' -derivedDataPath "$trial_dir/DerivedData" build-for-testing
trial_runfile="$(python3 -B - "$trial_dir" <<'PY'
from pathlib import Path
import sys
files=list((Path(sys.argv[1])/'DerivedData/Build/Products').glob('*.xctestrun'))
if len(files)!=1:raise SystemExit('Exactly one built test run file required; nothing launched')
print(files[0])
PY
)"
python3 -B tests/NativeUI/verify_discussion_target.py --xctestrun "$trial_runfile" \
  --app "$trial_dir/DerivedData/Build/Products/Debug/UIAcceptance.app" \
  --binary "$PWD/.build/discussion-candidate/debug/BeanieKit" \
  --resources "$PWD/.build/discussion-candidate/debug/BeanieKit_BeanieKit.bundle" \
  --work "$trial_dir" --receipt "$trial_dir/target-before-launch.json"
# No rebuild between verification and launch. The .xctestrun binds the checked app.
xcodebuild test-without-building -xctestrun "$trial_runfile" -destination 'platform=macOS' -resultBundlePath "$trial_dir/UIDiscussion.xcresult"
printf 'Authorized UI discussion evidence: %s\n' "$trial_dir"
