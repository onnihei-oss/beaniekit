#!/usr/bin/env bash
# Launch the freshly extracted fixture candidate with XCUITest.
set -euo pipefail
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --preflight-only && "$1" != --native-fixture ) ]]; then
    printf 'Usage: %s [--preflight-only|--native-fixture]\n' "$0" >&2
    exit 2
fi
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
bash scripts/make-dev-app.sh
source scripts/cleanup_on_pass.sh
source scripts/ui_suite_lock.sh
batch_test_work="$(mktemp -d /private/tmp/beaniekit-batch-ui.XXXXXX)"
beaniekit_run_work="$batch_test_work"
trap beaniekit_ui_exit EXIT
printf 'Fixture evidence: %s\n' "$batch_test_work"
staged="$batch_test_work/Storage Candidate"
mkdir -p "$staged"
ditto .build/BeanieKit.app "$staged/BeanieKit.app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.beaniekit.guardian-batch-acceptance' \
    "$staged/BeanieKit.app/Contents/Info.plist"
for file in Package.swift scripts/process_host.py roundtable/team_runner.py toolbox/audit.py guardian/*.py tests/test_storage_batch_cli.py; do
    mkdir -p "$staged/$(dirname "$file")"
    cp "$file" "$staged/$file"
done
archive="$batch_test_work/Storage Candidate.zip"
ditto -c -k --keepParent "$staged" "$archive"
shasum -a 256 "$archive"
ditto -x -k "$archive" "$batch_test_work/Fresh Extraction"
candidate="$batch_test_work/Fresh Extraction/Storage Candidate"
(
    cd "$candidate"
    /usr/bin/python3 -B -m unittest discover -s tests -p 'test_storage_batch_cli.py'
)
if [[ "${1:-}" == --preflight-only ]]; then
    test -x "$candidate/BeanieKit.app/Contents/MacOS/GuardianTrash"
    exit 0
fi
if [[ "${1:-}" == --native-fixture ]]; then
    set -- --guardian-batch-native
else
    set --
fi
# Xcode's sandboxed test runner cannot write outside its container, so the fixture is staged here.
fixture="$(mktemp -d /private/tmp/guardian-fixture-XXXXXX)"
printf 'Guardian fixture: %s\n' "$fixture"
mkdir "$fixture/Downloads" "$fixture/Keepers"
for file in Keepers/keeper.bin Downloads/copy-0.bin Downloads/copy-1.bin Downloads/copy-2.bin Downloads/copy-3.bin; do
    printf 'storage fixture' > "$fixture/$file"
    touch -t "$(date -v-2d +%Y%m%d%H%M)" "$fixture/$file"
done
python3 -B tests/NativeUI/make_project.py --repo "$PWD" --work "$batch_test_work" \
    --guardian-batch-candidate "$candidate" --guardian-batch-fixture "$fixture" "$@"
if xcodebuild -project "$batch_test_work/NativeUI.xcodeproj" -scheme NativeScreens \
    -destination 'platform=macOS' -derivedDataPath "$batch_test_work/DerivedData" \
    -resultBundlePath "$batch_test_work/GuardianBatch.xcresult" test; then
    # The test verified every survivor; only a passed fixture is disposable.
    rm -rf "$fixture"
else
    printf 'Guardian fixture retained for recovery: %s\n' "$fixture" >&2
    exit 1
fi
