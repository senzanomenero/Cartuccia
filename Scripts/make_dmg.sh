#!/bin/bash
# Builds the universal app and packs it in dist/Cartuccia-<version>.dmg (app + shortcut to Applications, nothing else).
set -euo pipefail
cd "$(dirname "$0")/.."
# Any missing or unverified component stops here: what README.md declares as included must really be in the app.
[ -s Resources/thor/nszrs ] || { echo "✗ Resources/thor/nszrs is missing: run Scripts/build_thor_tools.sh" >&2; exit 1; }
STRICT=1 bash build.sh --universal
bash Scripts/check_bundle.sh Cartuccia.app
# Which signature the release carries: the constant "Cartuccia" identity, or ad-hoc when it was not found (see build.sh).
SIGNED_BY="$(codesign -dvv Cartuccia.app 2>&1 | sed -n 's/^Authority=//p' | head -1)"
if [ -n "$SIGNED_BY" ]; then echo "→ Release signed by \"$SIGNED_BY\""
else echo "⚠️  Release signed ad-hoc: macOS will treat every update as a new app (see docs/Firma.md)."; fi
V="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Cartuccia.app/Contents/Info.plist | tr ' ' '-')"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p dist "$WORK/img"
ditto --norsrc --noextattr Cartuccia.app "$WORK/img/Cartuccia.app"
find "$WORK/img" -name .DS_Store -delete
bash Scripts/check_bundle.sh "$WORK/img/Cartuccia.app"
ln -s /Applications "$WORK/img/Applications"
cp LICENSE "$WORK/img/License.txt"
hdiutil create -quiet -volname "Cartuccia" -srcfolder "$WORK/img" -format UDZO -ov "dist/Cartuccia-$V.dmg"
(cd dist && shasum -a 256 "Cartuccia-$V.dmg" | tee "Cartuccia-$V.dmg.sha256")
