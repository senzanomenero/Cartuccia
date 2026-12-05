#!/bin/bash
# Checks that an app bundle contains everything README.md and THIRD_PARTY.md declare as included, for both architectures,
# and that its signature is intact. Used by Scripts/make_dmg.sh before packing.
#   bash Scripts/check_bundle.sh Cartuccia.app [--native]     (--native: this Mac's architecture is enough)
set -euo pipefail
APP="${1:?app bundle}"
R="$APP/Contents/Resources"
bad=0
fail() { echo "✗ $1" >&2; bad=1; }
for f in bin/adb bin/7zz scrcpy/scrcpy scrcpy/scrcpy-server thor/nszrs ThorMenu.dylib esde/es_systems.xml esde/es_find_rules.xml esde/LICENSE Kofi/kofi_symbol.png \
         AppIcon.icns en.lproj/Localizable.strings licenses/LICENSE licenses/THIRD_PARTY.md \
         licenses/adb-NOTICE.txt licenses/7-Zip-License.txt licenses/scrcpy-LICENSE.txt licenses/scrcpy-components.txt licenses/nszrs-LICENSES.txt; do
  [ -s "$R/$f" ] || fail "missing: Contents/Resources/$f"
done
# Italian texts are the keys themselves: its file is there but may be empty
[ -e "$R/it.lproj/Localizable.strings" ] || fail "missing: it.lproj"
for f in bin/adb bin/7zz scrcpy/scrcpy; do [ -x "$R/$f" ] || fail "not executable: $f"; done
universal() { lipo "$1" -verify_arch arm64 x86_64 2>/dev/null || fail "not universal: $1"; }
for f in "$R/bin/adb" "$R/bin/7zz" "$R/scrcpy/scrcpy" "$R/ThorMenu.dylib"; do [ -f "$f" ] && universal "$f"; done
[ "${2:-}" = "--native" ] || universal "$APP/Contents/MacOS/Cartuccia"
[ ! -f "$R/thor/nszrs" ] || file "$R/thor/nszrs" | grep -q "ELF 64-bit.*aarch64" || fail "nszrs is not an ARM64 Linux binary"
codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"EQHXZ8M8AV\"" "$R/bin/adb" 2>/dev/null || fail "adb is not signed by Google"
codesign --verify --strict "$APP" || fail "signature"
[ "$bad" = 0 ] || exit 1
echo "✓ $APP is complete"
