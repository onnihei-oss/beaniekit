#!/usr/bin/env bash
# Actual app settings/controller code, offscreen and offline; generated data only.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/creative-candidate/module-cache"
swift build --scratch-path .build/creative-candidate --cache-path .build/creative-candidate/cache \
 --config-path .build/creative-candidate/config --security-path .build/creative-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
switch_check_work="$(mktemp -d /private/tmp/beaniekit-workspace-switch.XXXXXX)"
beaniekit_run_work="$switch_check_work"
trap beaniekit_cleanup EXIT
python3 -B - "$PWD" "$switch_check_work" <<'PY'
from pathlib import Path
import sys,shutil,hashlib,json
repo,work=map(Path,sys.argv[1:]);sources=work/'sources';sources.mkdir()
hashes={}
for file in (repo/'macOS/BeanieKit').glob('*.swift'):
 text=file.read_text();hashes[file.name]=hashlib.sha256(file.read_bytes()).hexdigest()
 if file.name=='BeanieKitApp.swift':
  assert text.count('@main\nstruct BeanieKitApp: App')==1
  text=text.replace('@main\nstruct BeanieKitApp: App','struct BeanieKitApp: App')
 (sources/file.name).write_text(text)
accessors=list((repo/'.build/creative-candidate').glob('*/debug/BeanieKit.build/DerivedSources/resource_bundle_accessor.swift'));assert len(accessors)==1
shutil.copy2(accessors[0],sources/'resource_bundle_accessor.swift')
(work/'production-source-hashes.json').write_text(json.dumps(hashes,indent=2)+'\n')
fixture=work/'fixture';fixture.mkdir()
for name in ['Package.swift','scripts/process_host.py','roundtable/team_runner.py','guardian/beaniekit_guardian.py','toolbox/audit.py']:
 dst=fixture/name;dst.parent.mkdir(parents=True,exist_ok=True);dst.write_text('Offline switch fixture; no executable helpers.\n')
PY
xcrun swiftc -parse-as-library -I .build/creative-candidate/debug/Modules \
 -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap -module-cache-path .build/creative-candidate/ModuleCache \
 -target "$(uname -m)-apple-macos14.0" "$switch_check_work"/sources/*.swift \
 tests/NativeUI/WorkspaceSwitchChecks.swift tests/NativeUI/DecisionWorkControllerChecks.swift tests/NativeUI/ResultReviewControllerChecks.swift .build/creative-candidate/debug/BeanieKitCore.build/*.o \
 -o "$switch_check_work/check" -lsqlite3
BEANIEKIT_ROOT="$switch_check_work/fixture" "$switch_check_work/check" "$switch_check_work/fixture"
printf 'Workspace switch guard evidence: %s\n' "$switch_check_work"
