#!/usr/bin/env bash
# Explicitly opted-in real mixed subscription/local test, never a default suite.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != --approve-mixed-auto-team-trial || $# != 1 ]]; then
    printf '%s\n' 'Requires --approve-mixed-auto-team-trial for one native five-call mixed Auto team.' \
      'Existing Codex/Claude logins + installed local-only qwen2.5:3b; 45s/turn,180s total,no fallback/retry/download/start.'
    exit 2
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
bash scripts/make-dev-app.sh
trial_work="$(mktemp -d /private/tmp/beaniekit-mixed-team.XXXXXX)"
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$trial_work" --approve-mixed-auto-team-trial
xcodebuild -project "$trial_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$trial_work/DerivedData" -resultBundlePath "$trial_work/MixedAutoTeam.xcresult" test
printf 'Approved mixed Auto team evidence: %s\n' "$trial_work"
