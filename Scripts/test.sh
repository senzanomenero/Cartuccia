#!/bin/bash
# Esegue i test (swift-testing). Con Xcode installato basta `swift test`;
# con i soli Command Line Tools servono i percorsi di Testing.framework e del plugin delle macro.
set -euo pipefail
cd "$(dirname "$0")/.."
CLT=/Library/Developer/CommandLineTools
if [ "$(xcode-select -p)" = "$CLT" ]; then
  FW="$CLT/Library/Developer/Frameworks"
  exec swift test \
    -Xswiftc -F -Xswiftc "$FW" \
    -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
    -Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing" \
    -Xlinker -rpath -Xlinker "$FW" \
    "$@"
fi
exec swift test "$@"
