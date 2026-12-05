#!/bin/bash
# Downloads the OFFICIAL macOS builds of adb, 7zz and scrcpy that are placed inside the app bundle (Contents/Resources).
# Nothing here is committed to git: `Resources/bin` is in .gitignore. Every archive is pinned to an exact version and
# checked against its SHA-256 before being opened; on any mismatch the script stops and leaves nothing behind.
#
#   adb  Android SDK Platform-Tools, Google — universal binary, signed by Google (the signature is checked and kept)
#        SHA-1 published by Google: https://dl.google.com/android/repository/repository2-3.xml
#        (d48920e2650321710b4d15d3acd9e277d59cd55b for r37.0.3); the SHA-256 below is of that same file.
#   7zz  7-Zip, Igor Pavlov — one build per architecture, joined with lipo into a universal binary
#        SHA-256 published by GitHub for each release asset: https://github.com/ip7z/7zip/releases/tag/26.06
#   scrcpy  Genymobile (Apache-2.0) — official macOS archives, one per architecture. The executable is statically linked
#        (SDL, FFmpeg, dav1d, libusb, zlib inside; only system libraries outside), so the two builds are joined with lipo
#        into a universal binary. scrcpy-server is the same file in both archives and is checked on its own.
#        SHA-256 published in SHA256SUMS.txt and by GitHub: https://github.com/Genymobile/scrcpy/releases/tag/v5.0.1
set -euo pipefail
cd "$(dirname "$0")/.."

ADB_URL="https://dl.google.com/android/repository/platform-tools_r37.0.3-darwin.zip"
ADB_SHA="df21339b9371fef9b19264404338dc686f59a88a1dce634b963da344909001d6"
Z_ARM_URL="https://github.com/ip7z/7zip/releases/download/26.06/7z2606-mac.tar.xz"
Z_ARM_SHA="b6f17920b4240940461dac8ef4009891881ac44d2a5ead625ede2ec8472185dd"
Z_X64_URL="https://github.com/ip7z/7zip/releases/download/26.06/7z2606-mac-x64.tar.xz"
Z_X64_SHA="3af68b124052da7fc2a246c96b0bea6a68bfee389baa788f4cead1a133445586"
S_VER="v5.0.1"
S_ARM_URL="https://github.com/Genymobile/scrcpy/releases/download/$S_VER/scrcpy-macos-aarch64-$S_VER.tar.gz"
S_ARM_SHA="33611e51977a8289e2e124b220f727895181ef2eb9060e0987a4dc2db9cf0d6b"
S_X64_URL="https://github.com/Genymobile/scrcpy/releases/download/$S_VER/scrcpy-macos-x86_64-$S_VER.tar.gz"
S_X64_SHA="31a5467a9e907f162b093267cbbab1276b15c6e709c2ea8159566a8d165beb50"
S_SERVER_SHA="764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536"
GOOGLE_TEAM="EQHXZ8M8AV"

STAMP="$ADB_SHA $Z_ARM_SHA $Z_X64_SHA $S_ARM_SHA $S_X64_SHA"
OUT="Resources/bin"
if [ -x "$OUT/adb" ] && [ -x "$OUT/7zz" ] && [ -x "$OUT/scrcpy/scrcpy" ] && [ "$(cat "$OUT/.stamp" 2>/dev/null)" = "$STAMP" ]; then
  echo "✓ adb, 7zz and scrcpy already downloaded and verified"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fetch() {   # url sha256 destination
  echo "→ $1"
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' "$1" -o "$3"
  local got; got="$(shasum -a 256 "$3" | cut -d' ' -f1)"
  if [ "$got" != "$2" ]; then
    echo "✗ SHA-256 mismatch for $1" >&2
    echo "  expected $2" >&2
    echo "  got      $got" >&2
    exit 1
  fi
}

fetch "$ADB_URL" "$ADB_SHA" "$WORK/adb.zip"
fetch "$Z_ARM_URL" "$Z_ARM_SHA" "$WORK/7z-arm.tar.xz"
fetch "$Z_X64_URL" "$Z_X64_SHA" "$WORK/7z-x64.tar.xz"
fetch "$S_ARM_URL" "$S_ARM_SHA" "$WORK/scrcpy-arm.tar.gz"
fetch "$S_X64_URL" "$S_X64_SHA" "$WORK/scrcpy-x64.tar.gz"

mkdir -p "$WORK/arm" "$WORK/x64" "$WORK/out/licenses"
unzip -q "$WORK/adb.zip" platform-tools/adb platform-tools/NOTICE.txt -d "$WORK"
tar -xf "$WORK/7z-arm.tar.xz" -C "$WORK/arm" 7zz License.txt
tar -xf "$WORK/7z-x64.tar.xz" -C "$WORK/x64" 7zz
S_ARM="scrcpy-macos-aarch64-$S_VER" S_X64="scrcpy-macos-x86_64-$S_VER"
tar -xzf "$WORK/scrcpy-arm.tar.gz" -C "$WORK/arm" "$S_ARM/scrcpy" "$S_ARM/scrcpy-server" "$S_ARM/LICENSE" "$S_ARM/disconnected.png"
tar -xzf "$WORK/scrcpy-x64.tar.gz" -C "$WORK/x64" "$S_X64/scrcpy" "$S_X64/scrcpy-server"
for srv in "$WORK/arm/$S_ARM/scrcpy-server" "$WORK/x64/$S_X64/scrcpy-server"; do
  [ "$(shasum -a 256 "$srv" | cut -d' ' -f1)" = "$S_SERVER_SHA" ] || { echo "✗ SHA-256 mismatch for $srv" >&2; exit 1; }
done
# only system libraries may be linked: the executable must not depend on anything outside the bundle
for exe in "$WORK/arm/$S_ARM/scrcpy" "$WORK/x64/$S_X64/scrcpy"; do
  if otool -L "$exe" | tail -n +2 | grep -vE '^[[:space:]]+/(System/Library|usr/lib)/'; then
    echo "✗ scrcpy links a library outside macOS: $exe" >&2; exit 1
  fi
done

# adb must really be signed by Google
codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$GOOGLE_TEAM\"" \
  "$WORK/platform-tools/adb"

cp "$WORK/platform-tools/adb" "$WORK/out/adb"
lipo -create "$WORK/arm/7zz" "$WORK/x64/7zz" -output "$WORK/out/7zz"
codesign --force -s - "$WORK/out/7zz"           # joining the two builds needs a new ad-hoc signature
cp "$WORK/platform-tools/NOTICE.txt" "$WORK/out/licenses/adb-NOTICE.txt"
cp "$WORK/arm/License.txt" "$WORK/out/licenses/7-Zip-License.txt"
mkdir -p "$WORK/out/scrcpy"
lipo -create "$WORK/arm/$S_ARM/scrcpy" "$WORK/x64/$S_X64/scrcpy" -output "$WORK/out/scrcpy/scrcpy"
codesign --force -s - "$WORK/out/scrcpy/scrcpy"   # joining the two builds needs a new ad-hoc signature
cp "$WORK/arm/$S_ARM/scrcpy-server" "$WORK/arm/$S_ARM/disconnected.png" "$WORK/out/scrcpy/"
cp "$WORK/arm/$S_ARM/LICENSE" "$WORK/out/licenses/scrcpy-LICENSE.txt"
chmod 755 "$WORK/out/adb" "$WORK/out/7zz" "$WORK/out/scrcpy/scrcpy"
printf '%s' "$STAMP" > "$WORK/out/.stamp"
for f in adb 7zz scrcpy/scrcpy; do
  lipo "$WORK/out/$f" -verify_arch arm64 x86_64 || { echo "✗ $f is not universal" >&2; exit 1; }
done

rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
cp -R "$WORK/out" "$OUT"
echo "✓ $OUT/adb, $OUT/7zz, $OUT/scrcpy (universal, verified)"
