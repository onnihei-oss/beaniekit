#!/usr/bin/env bash
# Separate fixture-only executable: fixed catalogues and in-memory team/local responses.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --scratch-path .build/auto-team-candidate --cache-path .build/auto-team-candidate/cache \
    --config-path .build/auto-team-candidate/config --security-path .build/auto-team-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
ui_work="$(mktemp -d /private/tmp/beaniekit-auto-team.XXXXXX)"
beaniekit_run_work="$ui_work"
trap beaniekit_ui_exit EXIT
python3 -B - "$PWD" "$ui_work" <<'PY'
from pathlib import Path
import sys,shutil
repo,work=map(Path,sys.argv[1:]);sources=work/'fixture-sources';sources.mkdir()
for src in (repo/'macOS/BeanieKit').glob('*.swift'):shutil.copy2(src,sources/src.name)
accessors=list((repo/'.build/auto-team-candidate').glob('*/debug/BeanieKit.build/DerivedSources/resource_bundle_accessor.swift'))
if len(accessors)!=1:raise SystemExit('Unique isolated candidate resource accessor required')
shutil.copy2(accessors[0],sources/'resource_bundle_accessor.swift')
replacements={
 'AutoTeamView.swift':('await TeamCatalog.load()','AutoTeamFixture.catalog'),
 'BeanieKitApp.swift':('RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), project: currentProject)','RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), liveService: TeamRoundtableService(client: AutoTeamFixtureClient()), project: currentProject)'),
 'LocalAIView.swift':('@StateObject private var local = LocalAIController()','@StateObject private var local = LocalAIController(adapter: LocalAIAdapter(transport: LocalHistoryFixtureTransport()))'),
}
for name,(old,new) in replacements.items():
 p=sources/name;text=p.read_text()
 if text.count(old)!=1:raise SystemExit('Cannot safely install isolated fixture: '+name)
 p.write_text(text.replace(old,new))
for name in ['AutoTeamFixture.swift','LocalHistoryFixtureTransport.swift']:shutil.copy2(repo/'tests/NativeUI'/name,sources/name)
PY
mkdir -p .build/auto-team-fixture
xcrun swiftc -parse-as-library -I .build/auto-team-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/auto-team-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    "$ui_work"/fixture-sources/*.swift .build/auto-team-candidate/debug/BeanieKitCore.build/*.o -o .build/auto-team-fixture/BeanieKit -lsqlite3
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$ui_work" --auto-team-fixture
xcrun swiftc -parse-as-library -I .build/auto-team-candidate/debug/Modules -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap \
    -module-cache-path .build/auto-team-candidate/ModuleCache -target "$(uname -m)-apple-macos14.0" \
    tests/NativeUI/SeedSessions.swift .build/auto-team-candidate/debug/BeanieKitCore.build/*.o -o "$ui_work/seed-sessions" -lsqlite3
"$ui_work/seed-sessions" "$ui_work/xcode fixture workspace" "$PWD/qa/live-evidence/native-live-result.json"
xcodebuild -project "$ui_work/NativeUI.xcodeproj" -scheme NativeScreens -destination 'platform=macOS' \
    -derivedDataPath "$ui_work/DerivedData" -resultBundlePath "$ui_work/NativeScreens.xcresult" test "$@"
printf 'Auto team fixture evidence: %s\n' "$ui_work/NativeScreens.xcresult"
