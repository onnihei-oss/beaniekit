#!/usr/bin/env bash
# Native offscreen production-renderer audit. Never opens a window or calls a model.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || "$1" != /* || -e "$1" || ! -d "$(dirname "$1")" ]]; then
    printf 'Provide one new absolute output folder with an existing parent.\n' >&2
    exit 2
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
butler_render_work="$(mktemp -d /private/tmp/beaniekit-butler-render.XXXXXX)"
butler_render_app="$butler_render_work/RenderAudit.app"
mkdir -p "$butler_render_app/Contents/MacOS" "$butler_render_app/Contents/Resources" .build/butler-render/cache
python3 -B - "$butler_render_app" <<'PY'
from pathlib import Path
import plistlib,shutil,sys
app=Path(sys.argv[1])
info={'CFBundleIdentifier':'local.beaniekit.render-audit','CFBundleExecutable':'RenderAudit','CFBundlePackageType':'APPL','LSUIElement':True}
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
for name in ['ButlerThinking-v2.png','ButlerWave-v2.png','ButlerGreeting-v3.png','ButlerGreeting-v4.png']:
    shutil.copy2(Path('macOS/BeanieKit/Resources')/name,app/'Contents/Resources'/name)
PY
xcrun swiftc -parse-as-library -DUI_WORKER_STANDALONE -DUI_WORKER_ANIMATED -DUI_WORKER_ART_V3 \
    -module-cache-path .build/butler-render/cache -target "$(uname -m)-apple-macos14.0" \
    Sources/BeanieKitCore/UIWorkerStyle.swift macOS/BeanieKit/UIWorkerDesign.swift \
    macOS/BeanieKit/UIWorkerCandidateSurface.swift macOS/BeanieKit/ButlerSpritePortrait.swift \
    tests/NativeUI/ButlerRenderAudit.swift -o "$butler_render_app/Contents/MacOS/RenderAudit"
"$butler_render_app/Contents/MacOS/RenderAudit" "$1"
