#!/usr/bin/env bash
# Explicitly opted-in real subscription test; never invoked by verify/default UI.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != --approve-codex-auto-team-trial || $# != 1 ]]; then
    printf '%s\n' 'Requires --approve-codex-auto-team-trial for one native four-call Codex-only Auto team.' \
      'Existing ChatGPT login only. GPT-6.1 Sol + GPT-6 Astra, 45s/turn, 180s total, no API fallback/retry.'
    exit 2
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
bash scripts/make-dev-app.sh
trial_work="$(mktemp -d /private/tmp/beaniekit-codex-team.XXXXXX)"
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$trial_work" --approve-codex-auto-team-trial
xcodebuild -project "$trial_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$trial_work/DerivedData" -resultBundlePath "$trial_work/CodexAutoTeam.xcresult" test
printf 'Approved Codex Auto team evidence: %s\n' "$trial_work"
