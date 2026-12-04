#!/usr/bin/env bash
# Workbench (bk2) screen tests: the same fixture workspace and production binary as test-native-ui.sh,
# with every tests/NativeUI/Workbench*Tests.swift file as the test source (one class per file; they are joined into
# the single test file the fixture project compiles). Providers are /usr/bin/false; no model or network calls.
# Extra arguments go to xcodebuild (for example -only-testing:NativeScreenTests/WorkbenchScreenTests/test01GalleryFontsAndStates).
# Only one BeanieKit UI suite runs at a time: a second caller waits for the lock (up to 90 minutes) instead of failing.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
trap beaniekit_ui_exit EXIT
bash scripts/make-dev-app.sh
ui_work="$(mktemp -d /private/tmp/beaniekit-workbench-ui.XXXXXX)"
beaniekit_run_work="$ui_work"
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$ui_work"
# Same placeholder substitution as make_project.py, applied to the Workbench test source.
python3 -B - "$PWD" "$ui_work" <<'PY'
import json, sys
from pathlib import Path
repo, work = map(Path, sys.argv[1:])
needle = '"__BEANIEKIT_UI_FIXTURE_ROOT__"'
root = json.dumps(str(work / 'xcode fixture workspace'), ensure_ascii=False)
parts = []
for path in sorted((repo / 'tests/NativeUI').glob('Workbench*Tests.swift')):
    source = path.read_text()
    if source.count(needle) != 1: raise SystemExit(f'{path.name} needs exactly one fixture root placeholder')
    parts.append(f'// ---- {path.name} ----\n' + source.replace(needle, root))
if not parts: raise SystemExit('No Workbench test sources found')
(work / 'NativeScreenTests.swift').write_text('\n'.join(parts))
PY
xcrun swiftc -parse-as-library -I .build/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedSessions.swift .build/debug/BeanieKitCore.build/*.o \
    -o "$ui_work/seed-sessions" -lsqlite3
"$ui_work/seed-sessions" "$ui_work/xcode fixture workspace" "$PWD/qa/live-evidence/native-live-result.json"
xcodebuild -project "$ui_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$ui_work/DerivedData" \
    -resultBundlePath "$ui_work/WorkbenchScreens.xcresult" test "$@"
printf 'Workbench UI test evidence: %s\n' "$ui_work/WorkbenchScreens.xcresult"
