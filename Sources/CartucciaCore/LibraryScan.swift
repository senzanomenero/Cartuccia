import Foundation
import ADBKit

/// Comando che legge tutte le cartelle console in una volta (solo lettura).
public enum LibraryScan {
    /// Per ogni cartella: «D|nome|nome esteso|estensioni», poi i suoi elementi «tipo|byte|./cartella/nome».
    /// Percorsi con `./` davanti (una cartella «-x» non diventa un'opzione), `printf` al posto di `echo` (che su Android
    /// interpreta le barre rovesciate), nomi con un a capo saltati.
    public static func script(root: String) -> String {
        """
        cd -- \(AndroidShell.quote(root)) 2>/dev/null || exit 3
        nl='
        '
        for d in */; do d=${d%/}; [ -d "./$d" ] || continue
          case "$d" in *"$nl"*) continue;; esac
          f=""; e=""
          if [ -f "./$d/systeminfo.txt" ]; then f=$(sed -n 5p "./$d/systeminfo.txt"); e=$(sed -n 8p "./$d/systeminfo.txt"); fi
          printf 'D|%s|%s|%s\\n' "$d" "$f" "$e"
          find "./$d" -mindepth 1 -maxdepth 1 \(AndroidShell.skipNewlines) -exec stat -c '%F|%s|%n' {} + 2>/dev/null
        done
        exit 0
        """
    }

    /// «./gba/Gioco.gba» → «gba/Gioco.gba».
    public static func relative(_ path: String) -> String { path.hasPrefix("./") ? String(path.dropFirst(2)) : path }
}
