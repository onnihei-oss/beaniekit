#!/usr/bin/env bash
# Actual native controller class, offscreen/offline. No compiler/provider action.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --scratch-path .build/creative-candidate --cache-path .build/creative-candidate/cache \
 --config-path .build/creative-candidate/config --security-path .build/creative-candidate/security --disable-keychain --disable-netrc
source scripts/cleanup_on_pass.sh
source_review_guard_root="$(mktemp -d /private/tmp/beaniekit-source-review-guards.XXXXXX)"
beaniekit_run_work="$source_review_guard_root"
trap beaniekit_cleanup EXIT
python3 -B - "$PWD" "$source_review_guard_root" <<'PY'
from pathlib import Path
import hashlib,shutil,sys
repo,root=map(Path,sys.argv[1:]);text=(repo/'macOS/BeanieKit/SourcePatchView.swift').read_text();marker='\nprivate enum SourceWorkerReview:'
assert text.count(marker)==1
library=text.split(marker)[0];assert library.count('final class SourcePatchLibrary:')==1
production_hash=hashlib.sha256(library.encode()).hexdigest()
# Deterministic final-return delay in this disposable copy only.
needle='        try await review.recheck(root: root, projectID: projectID)\n'
assert library.count(needle)==1
library=library.replace(needle,needle+'        await SourceHandoffReturnGate.shared.pauseIfArmed()\n')
(root/'NativeLibrary.swift').write_text(library)
(root/'library-sha256.txt').write_text(production_hash+'\n')
(root/'instrumented-library-sha256.txt').write_text(hashlib.sha256(library.encode()).hexdigest()+'\n')
fixture=root/'fixture';fixture.mkdir()
for name in ['Package.swift','scripts/process_host.py','roundtable/team_runner.py','guardian/beaniekit_guardian.py','toolbox/audit.py','creative/SourcePreviewMain.swift','creative/source_preview.py','roundtable/live_service.py']:
 target=fixture/name;target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(repo/name,target)
PY
xcrun swiftc -parse-as-library -I .build/creative-candidate/debug/Modules \
 -Xcc -fmodule-map-file=Sources/CSQLite/module.modulemap -module-cache-path .build/creative-candidate/ModuleCache \
 -target "$(uname -m)-apple-macos14.0" "$source_review_guard_root/NativeLibrary.swift" \
 tests/NativeUI/SourcePreviewLibraryChecks.swift tests/NativeUI/SourceWorkHandoffChecks.swift .build/creative-candidate/debug/BeanieKitCore.build/*.o \
 -o "$source_review_guard_root/check" -lsqlite3
"$source_review_guard_root/check" "$source_review_guard_root/fixture"
printf 'Source review guard fixture: %s\n' "$source_review_guard_root"
