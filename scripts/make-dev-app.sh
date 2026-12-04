#!/usr/bin/env bash
# Builds a local BeanieKit.app in .build; no installation, notarization or release.
#   bash scripts/make-dev-app.sh            debug build
#   bash scripts/make-dev-app.sh release    optimized build
# The app records this checkout in its Info.plist (BKWorkspaceRoot), so a copy outside the checkout
# (for example in ~/Applications) still finds the engines and local-data/.
# Signs with the "BeanieKit Dev" code-signing identity when the keychain has it, trusted or not: the
# signature then names a fixed certificate, so Keychain "Always Allow" survives rebuilds. Ad-hoc
# otherwise. BEANIEKIT_SIGN_IDENTITY picks another identity.
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-debug}"
if [[ "$config" != debug && "$config" != release ]]; then
  printf 'Usage: bash scripts/make-dev-app.sh [debug|release]\n' >&2
  exit 2
fi
bash scripts/build-mac.sh build -c "$config"
scratch="${BEANIEKIT_SCRATCH:-.build}"
products="$scratch/$config"
bundle="$PWD/.build/BeanieKit.app"
prefix="io.github.onnihei-oss.beaniekit"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$products/BeanieKit" "$bundle/Contents/MacOS/BeanieKit"
cp "$products/GuardianTrash" "$bundle/Contents/MacOS/GuardianTrash"
ditto "$products/BeanieKit_BeanieKit.bundle" "$bundle/Contents/Resources/BeanieKit_BeanieKit.bundle"
cp macOS/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
cp macOS/BeanieKit-DevInfo.plist "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :BKWorkspaceRoot string $PWD" "$bundle/Contents/Info.plist"
# The commit this bundle was built from: the app compares it with the checkout's HEAD at launch and warns when
# the engines (roundtable/, guardian/, scripts/) have moved on since. Skipped outside a git checkout.
if commit="$(git rev-parse HEAD 2>/dev/null)" && [ -n "$commit" ]; then
  /usr/libexec/PlistBuddy -c "Add :BeanieKitSourceCommit string $commit" "$bundle/Contents/Info.plist"
fi
# The bundle version is the first "## vX.Y.Z" heading of CHANGELOG.md, set on the built plist (not the source plist).
version="$(sed -n 's/^## v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' CHANGELOG.md | head -n 1)"
if [ -z "$version" ]; then
  printf 'Error: no "## vX.Y.Z" heading found in CHANGELOG.md.\n' >&2
  exit 1
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $version" "$bundle/Contents/Info.plist"
cli="$PWD/$products/roundtable-live"
identity="${BEANIEKIT_SIGN_IDENTITY:-BeanieKit Dev}"
# No -v: a self-signed certificate is listed as not trusted, but codesign can still sign with it.
if security find-identity -p codesigning | grep -qF "\"$identity\""; then
  sign="$identity"
else
  sign="-"
  printf 'Warning: no "%s" code-signing identity, so the app is signed ad-hoc.\n' "$identity" >&2
  printf 'Keychain "Always Allow" choices will not survive the next rebuild. To fix: Keychain Access > Certificate Assistant >\n' >&2
  printf 'Create a Certificate..., name "%s", Self-Signed Root, Code Signing.\n' "$identity" >&2
fi
# Nested code first, then the bundle; fixed identifiers keep the designated requirement stable.
codesign --force --sign "$sign" --identifier "$prefix.guardiantrash" "$bundle/Contents/MacOS/GuardianTrash"
codesign --force --sign "$sign" "$bundle"
codesign --verify --strict "$bundle"
if [ -x "$cli" ]; then
  codesign --force --sign "$sign" --identifier "$prefix.roundtable-live" "$cli"
  printf 'Command-line tool: %s\n' "$cli"
fi
printf 'App (%s): %s (signed: %s)\n' "$config" "$bundle" "$([ "$sign" = "-" ] && echo ad-hoc || echo "$sign")"
printf 'Open that app in Finder, or copy it to ~/Applications. This is not a notarized release.\n'
