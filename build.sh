#!/bin/bash
# Builds "Cartuccia.app" in the project folder (ad-hoc signature).
#   bash build.sh              this Mac's architecture only
#   bash build.sh --universal  Apple Silicon + Intel (what gets distributed)
# With STRICT=1 (used by Scripts/make_dmg.sh) a missing component stops the build instead of being skipped.
# The official adb and 7zz are downloaded and verified by Scripts/fetch_tools.sh, then copied into the bundle.
set -euo pipefail
cd "$(dirname "$0")"

APP="Cartuccia.app"
EXE="Cartuccia"

if ! xcrun --sdk macosx --find swiftc >/dev/null 2>&1; then
  echo "Xcode Command Line Tools are required: starting their installer."
  xcode-select --install || true
  echo "When it is done, run again:  bash build.sh"
  exit 1
fi

UNIVERSAL=0
[ "${1:-}" = "--universal" ] && UNIVERSAL=1

echo "→ Building (release)…"
swift build -c release --product "$EXE"
BIN="$(swift build -c release --show-bin-path)/$EXE"
if [ "$UNIVERSAL" = 1 ]; then
  echo "→ Building for Intel too…"
  swift build -c release --product "$EXE" --triple arm64-apple-macosx14.0
  swift build -c release --product "$EXE" --triple x86_64-apple-macosx14.0
  ARM="$(swift build -c release --triple arm64-apple-macosx14.0 --show-bin-path)/$EXE"
  X86="$(swift build -c release --triple x86_64-apple-macosx14.0 --show-bin-path)/$EXE"
  BIN="$(mktemp -d)/$EXE"
  lipo -create "$ARM" "$X86" -output "$BIN"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Cartuccia"
strip -S -x "$APP/Contents/MacOS/Cartuccia" 2>/dev/null || true   # smaller, no debug symbols

if [ -f Resources/icon.png ]; then
  echo "→ Creating the icon…"
  TMP="$(mktemp -d)"
  ICONSET="$TMP/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Resources/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2))
    sips -z $d $d Resources/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$TMP"
fi

# Sounds (Scripts/make_sounds.py, Scripts/make_tool_sounds.py)
if [ -d Resources/Sounds ]; then
  cp -R Resources/Sounds "$APP/Contents/Resources/Sounds"
fi

# ES-DE emulator launch commands (MIT, with their license) for "Play"
if [ -d Resources/Kofi ]; then
  cp -R Resources/Kofi "$APP/Contents/Resources/Kofi"
fi

if [ -d Resources/esde ]; then
  cp -R Resources/esde "$APP/Contents/Resources/esde"
fi

# "Screen" menu for the Thor window (loaded into a local copy of scrcpy, see ScreenMirror.swift)
if [ -f Resources/thormenu/ThorMenu.m ]; then
  clang -dynamiclib -fobjc-arc -framework AppKit -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 \
    Resources/thormenu/ThorMenu.m -o "$APP/Contents/Resources/ThorMenu.dylib" || { echo "error: ThorMenu.dylib"; [ "${STRICT:-0}" = 0 ] || exit 1; }
fi

# Languages (Scripts/strings.sh): English by default, Italian optional
for l in Resources/Localization/*.lproj; do
  [ -d "$l" ] && cp -R "$l" "$APP/Contents/Resources/"
done

# Selectable app icons
# icone degli emulatori del catalogo (generate dalle fonti ufficiali, non nel repository)
if [ -d Resources/EmulatorIcons ]; then
  cp -R Resources/EmulatorIcons "$APP/Contents/Resources/EmulatorIcons"
fi
if [ -d Resources/AppIcons ]; then
  cp -R Resources/AppIcons "$APP/Contents/Resources/AppIcons"
fi

# Converter that runs on the Thor, if it was built (Scripts/build_thor_tools.sh)
if [ -f Resources/thor/nszrs ]; then
  mkdir -p "$APP/Contents/Resources/thor"
  cp Resources/thor/nszrs "$APP/Contents/Resources/thor/nszrs"
elif [ "${STRICT:-0}" != 0 ]; then
  echo "✗ Resources/thor/nszrs is missing: run Scripts/build_thor_tools.sh" >&2; exit 1
fi

# Official adb, 7zz and scrcpy (downloaded and checked by the script, never committed).
# scrcpy goes to Contents/Resources/scrcpy, where "Play on Mac" looks first (ScrcpyLocator).
if bash Scripts/fetch_tools.sh; then
  mkdir -p "$APP/Contents/Resources/bin"
  cp Resources/bin/adb Resources/bin/7zz "$APP/Contents/Resources/bin/"
  chmod 755 "$APP/Contents/Resources/bin/adb" "$APP/Contents/Resources/bin/7zz"
  cp -R Resources/bin/scrcpy "$APP/Contents/Resources/scrcpy"
  cp -R Resources/bin/licenses "$APP/Contents/Resources/licenses"
else
  [ "${STRICT:-0}" = 0 ] || { echo "✗ adb, 7zz and scrcpy could not be downloaded and verified" >&2; exit 1; }
  echo "⚠️  adb, 7zz and scrcpy not included: the app will look for them on this Mac."
fi
mkdir -p "$APP/Contents/Resources/licenses"
for f in LICENSE THIRD_PARTY.md Resources/thor/nszrs-LICENSES.txt Resources/licenses/scrcpy-components.txt; do
  [ -f "$f" ] && cp "$f" "$APP/Contents/Resources/licenses/$(basename "$f")"
done

VERSION="0.2"
# Types accepted by dropping on the Dock icon. Rank "None": Cartuccia never becomes the default app for them.
EXTS=""
if [ -f Resources/rom-extensions.txt ]; then
  while read -r e; do [ -n "$e" ] && EXTS="$EXTS<string>$e</string>"; done < Resources/rom-extensions.txt
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Cartuccia</string>
  <key>CFBundleDisplayName</key><string>Cartuccia</string>
  <key>CFBundleIdentifier</key><string>com.senzanomenero.cartuccia</string>
  <key>CFBundleExecutable</key><string>Cartuccia</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Used only to talk to your Thor over Wi-Fi (adb wireless debugging).</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Used only when you pick or drop something from an external drive. When adb starts it can look at every USB device, and macOS may count that as access: Cartuccia starts adb in a mode that avoids it. You can press Don't Allow if you don't use external drives.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Used for backups of game saves and for files you move from the Thor (Documents/Cartuccia), and to read files you pick or drop.</string>
  <key>NSDesktopFolderUsageDescription</key><string>Used only to read files you pick or drop from the Desktop, or to save there what you ask for.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Used only to read files you pick or drop from Downloads, or to save there what you ask for.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>ROM</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>None</string>
      <key>CFBundleTypeExtensions</key><array>$EXTS</array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>None</string>
      <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict>
  </array>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Send to Thor with Cartuccia</string></dict>
      <key>NSMessage</key><string>sendToThor</string>
      <key>NSPortName</key><string>Cartuccia</string>
      <key>NSRequiredContext</key><dict/>
      <key>NSSendFileTypes</key><array><string>public.item</string></array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.senzanomenero.cartuccia.item</string>
      <key>UTTypeDescription</key><string>Cartuccia item</string>
      <key>UTTypeConformsTo</key><array><string>public.item</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSLocalNetworkUsageDescription" = "Used only to talk to your Thor over Wi-Fi (adb wireless debugging).";
"NSRemovableVolumesUsageDescription" = "Used only when you pick or drop something from an external drive. When adb starts it can look at every USB device, and macOS may count that as access: Cartuccia starts adb in a mode that avoids it. You can press Don't Allow if you don't use external drives.";
"NSDocumentsFolderUsageDescription" = "Used for backups of game saves and for files you move from the Thor (Documents/Cartuccia), and to read files you pick or drop.";
"NSDesktopFolderUsageDescription" = "Used only to read files you pick or drop from the Desktop, or to save there what you ask for.";
"NSDownloadsFolderUsageDescription" = "Used only to read files you pick or drop from Downloads, or to save there what you ask for.";
STRINGS
cat > "$APP/Contents/Resources/it.lproj/InfoPlist.strings" <<'STRINGS'
"NSLocalNetworkUsageDescription" = "Usata solo per parlare con il tuo Thor via Wi‑Fi (Debug wireless di adb).";
"NSRemovableVolumesUsageDescription" = "Usato solo se scegli o trascini qualcosa da un disco esterno. All'avvio adb può guardare tutti i dispositivi USB e macOS può contarlo come un accesso: Cartuccia avvia adb in un modo che lo evita. Puoi premere Non consentire se non usi dischi esterni.";
"NSDocumentsFolderUsageDescription" = "Usata per i backup dei salvataggi e i file che sposti dal Thor (Documenti/Cartuccia), e per leggere i file che scegli o trascini.";
"NSDesktopFolderUsageDescription" = "Usata solo per leggere i file che scegli o trascini dalla Scrivania, o per salvarci ciò che chiedi.";
"NSDownloadsFolderUsageDescription" = "Usata solo per leggere i file che scegli o trascini da Download, o per salvarci ciò che chiedi.";
STRINGS
printf '"Send to Thor with Cartuccia" = "Invia al Thor con Cartuccia";\n' > "$APP/Contents/Resources/it.lproj/ServicesMenu.strings"

# Signing identity. A constant identity keeps macOS permissions (Documents, local network, removable volumes) across
# builds and updates: with ad-hoc signing every build looks like a new app. By default the code-signing identity named
# "Cartuccia" is used (a self-signed certificate in your keychain, see docs/Firma.md); CARTUCCIA_SIGN_IDENTITY picks
# another name, and "-" forces ad-hoc. If the identity (certificate + private key) is not found, the build is signed ad-hoc.
# The first time, macOS asks to let codesign use the key: choose "Always Allow".
SIGN_NAME="${CARTUCCIA_SIGN_IDENTITY:-Cartuccia}"
SIGN="-"
if [ "$SIGN_NAME" != "-" ]; then
  # Self-signed certificates are listed as "not trusted" but sign fine. The SHA-1 avoids ambiguity between same-named certificates.
  SIGN_HASH="$(security find-identity -p codesigning 2>/dev/null \
    | awk -v n="\"$SIGN_NAME\"" 'index($0, n) && $2 ~ /^[0-9A-F]{40}$/ { print $2; exit }')"
  if [ -n "$SIGN_HASH" ]; then
    SIGN="$SIGN_HASH"
    echo "→ Signing with \"$SIGN_NAME\" ($SIGN_HASH)"
  else
    echo "⚠️  Signing identity \"$SIGN_NAME\" not found in the keychain: signing ad-hoc."
  fi
fi
sign() {   # path
  codesign --force --timestamp=none -s "$SIGN" "$1" || {
    [ "$SIGN" = "-" ] && return 1
    echo "⚠️  Signing with \"$SIGN_NAME\" failed: signing ad-hoc."; SIGN="-"; codesign --force -s - "$1"; }
}

# Nested code first, then the app. No --deep: Google's signature on adb must stay as it is.
[ -f "$APP/Contents/Resources/ThorMenu.dylib" ] && sign "$APP/Contents/Resources/ThorMenu.dylib"
[ -f "$APP/Contents/Resources/bin/7zz" ] && sign "$APP/Contents/Resources/bin/7zz"
if [ -d "$APP/Contents/Resources/scrcpy" ]; then
  while IFS= read -r f; do
    file -b "$f" | grep -q "Mach-O" && sign "$f"
  done < <(find "$APP/Contents/Resources/scrcpy" -type f)
fi
sign "$APP"
codesign --verify --strict "$APP"

echo
echo "✅ $(pwd)/$APP"
