#!/usr/bin/env bash
# Actual native library state checks, offscreen and offline; never the working app.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --scratch-path .build/project-work-candidate --cache-path .build/project-work-candidate/cache \
    --config-path .build/project-work-candidate/config --security-path .build/project-work-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
work_preview_guard_root="$(mktemp -d /private/tmp/beaniekit-work-preview-guards.XXXXXX)"
beaniekit_run_work="$work_preview_guard_root"
trap beaniekit_cleanup EXIT
python3 -B - "$PWD" "$work_preview_guard_root" <<'PY'
from pathlib import Path
import hashlib,shutil,sys
repo,root=map(Path,sys.argv[1:])
source=(repo/'macOS/BeanieKit/UIImplementationView.swift').read_text()
separator='\nstruct UIImplementationView: View {'
assert source.count(separator)==1
library=source.split(separator)[0]
assert library.count('final class UIImplementationLibrary:')==1 and 'func openLinkedPreview(' in library
(root/'library-source-sha256.txt').write_text(hashlib.sha256(library.encode()).hexdigest()+'\n')
# Disposable final-return barrier only; never in the app. It makes cancellation
# after the saved-source check deterministic instead of relying on executor timing.
needle='        try await review.recheck(root: root)\n'
assert library.count(needle)==1
library=library.replace(needle,needle+'        await HandoffReturnGate.shared.pauseIfArmed()\n')
(root/'NativeLibrary.swift').write_text(library)
theme=(repo/'macOS/BeanieKit/WorkshopTheme.swift').read_text()
assert theme.count('enum WorkshopAssets {')==1 and theme.count('\nstruct ButlerPortrait: View {')==1
assets=theme[theme.index('enum WorkshopAssets {'):theme.index('\nstruct ButlerPortrait: View {')]
(root/'SharedAssets.swift').write_text('import SwiftUI\nimport AppKit\n'+assets+'\n')
accessors=list((repo/'.build/project-work-candidate').glob('*/debug/BeanieKit.build/DerivedSources/resource_bundle_accessor.swift'))
assert len(accessors)==1;shutil.copy2(accessors[0],root/'resource_bundle_accessor.swift')
fixture=root/'fixture';fixture.mkdir()
names=['Package.swift','scripts/process_host.py','roundtable/team_runner.py','guardian/beaniekit_guardian.py','toolbox/audit.py','Sources/BeanieKitCore/UIWorkerStyle.swift','macOS/BeanieKit/UIWorkerDesign.swift','macOS/BeanieKit/UIWorkerCandidateSurface.swift','creative/PreviewMain.swift','macOS/BeanieKit/Resources/ButlerPortrait-v1.png','creative/ui_worker.py','roundtable/live_service.py','macOS/BeanieKit/ButlerSpritePortrait.swift','macOS/BeanieKit/ButlerArmRig.swift','macOS/BeanieKit/ButlerContactRig.swift','macOS/BeanieKit/ButlerAttachedRig.swift']
names += ['macOS/BeanieKit/Resources/'+n for n in ['ButlerThinking-v2.png','ButlerWave-v2.png','ButlerGreeting-v3.png','ButlerGreeting-v4.png']]
for name in names:
    target=fixture/name;target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(repo/name,target)
PY
mkdir -p .build/work-preview-guards/cache
xcrun swiftc -parse-as-library -I .build/project-work-candidate/debug/Modules \
    -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap -module-cache-path .build/work-preview-guards/cache \
    -target "$(uname -m)-apple-macos14.0" "$work_preview_guard_root"/*.swift \
    tests/NativeUI/LinkedWorkPreviewChecks.swift tests/NativeUI/LocalAppearanceLibraryChecks.swift .build/project-work-candidate/debug/BeanieKitCore.build/*.o \
    -o "$work_preview_guard_root/check" -lsqlite3
"$work_preview_guard_root/check" "$work_preview_guard_root/fixture"
printf 'Native library guard fixture: %s\n' "$work_preview_guard_root"
