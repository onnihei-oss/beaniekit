#!/usr/bin/env bash
# Separate opt-in real local test. The ordinary native suite never runs this.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != --approve-small-local-planning-trial || $# != 1 ]]; then
    printf '%s\n' 'One real qwen2.5:3b trial requires --approve-small-local-planning-trial.' \
      'Question: What is one small next milestone for BeanieKit Roundtable? Give three concrete steps and one acceptance test.' \
      'Requires an already installed, running, local-only Ollama. No downloads, cloud calls or automatic retry.'
    exit 2
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
bash scripts/make-dev-app.sh
trial_work="$(mktemp -d /private/tmp/beaniekit-local-trial.XXXXXX)"
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$trial_work" --approve-small-local-planning-trial
xcodebuild -project "$trial_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$trial_work/DerivedData" \
    -resultBundlePath "$trial_work/LocalTrial.xcresult" test
printf 'Approved local trial evidence: %s\n' "$trial_work"
