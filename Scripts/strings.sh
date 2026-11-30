#!/bin/bash
# Lingue: estrae dal compilatore TUTTI i testi da tradurre (Text("…") di SwiftUI, L("…"),
# String(localized:)) e genera i file di traduzione dell'app.
#   Resources/Localization/keys.json   chiavi attuali (frasi italiane, con %@ / %lld al posto dei valori)
#   Resources/Localization/en.json     traduzioni inglesi (chiave → testo), da completare a mano
#   Resources/Localization/it.json     italiano diverso dalla chiave (pochi casi: singolare/plurale uguali in italiano)
#   Resources/Localization/intentional.json  "same": uguali in inglese apposta · "runtime": letti con LD(...)
#   Resources/Localization/en.lproj/Localizable.strings e it.lproj/   generati (it = le chiavi stesse)
# Stampa le chiavi senza traduzione (`--missing` per l'elenco completo).
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
# il compilatore scrive un file per nome: due sorgenti con lo stesso nome si sovrascrivono e i loro testi si perdono
DUP="$(find Sources -name '*.swift' ! -name Localization.swift ! -name main.swift -exec basename {} \; | sort | uniq -d)"
[ -z "$DUP" ] || { echo "error: sorgenti con lo stesso nome: $DUP"; exit 1; }
rm -rf .build/strings; swift build --product Cartuccia --scratch-path .build/strings \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$TMP" >/dev/null 2>&1 || {
  echo "error: compilazione per l'estrazione fallita"; exit 1; }
python3 - "$TMP" "${1:-}" <<'PY'
import json, glob, sys, os
tmp, mode = sys.argv[1], sys.argv[2]
keys = set()
for f in glob.glob(tmp + "/*.stringsdata"):
    d = json.load(open(f))
    if "/SelfTest.swift" in d.get("source", ""): continue
    for t, v in d.get("tables", {}).items():
        if t == "Localizable":
            keys.update(e["key"] for e in v)
keys = sorted(k for k in keys if k.strip())
base = "Resources/Localization"
json.dump(keys, open(f"{base}/keys.json", "w"), ensure_ascii=False, indent=1)
it = json.load(open(f"{base}/it.json"))
rules = json.load(open(f"{base}/intentional.json"))
en_path = f"{base}/en.json"
en = json.load(open(en_path)) if os.path.exists(en_path) else {}
def esc(s): return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
# anche le chiavi scritte a mano in en.json (testi decisi a runtime, letti con LD)
allkeys = sorted(set(keys) | set(en))
for lang, table in (("en", en), ("it", it)):
    os.makedirs(f"{base}/{lang}.lproj", exist_ok=True)
    with open(f"{base}/{lang}.lproj/Localizable.strings", "w") as out:
        for k in allkeys:
            if k in table: out.write(f'"{esc(k)}" = "{esc(table[k])}";\n')
missing = [k for k in keys if k not in en and k not in rules["same"]]
print(f"{len(keys)} testi · {len(keys) - len(missing)} tradotti in inglese · {len(missing)} da tradurre")
if mode == "--missing":
    print(json.dumps(missing, ensure_ascii=False, indent=0))
PY
rm -rf "$TMP"
