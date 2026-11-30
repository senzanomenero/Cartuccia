import Foundation

/// Controllo BIOS: quali file servono per console e se quelli che l'utente ha già sono quelli giusti.
/// Cartuccia non scarica né fornisce BIOS: confronta solo nomi, dimensioni e MD5 dei file presenti.
public enum BIOSCatalog {
    public enum Need: Sendable { case required, optional, none }

    public struct Known: Sendable { public let md5: String; public let label: String }

    /// Un file BIOS (o gruppo di alternative: basta uno tra `names`).
    public struct Item: Sendable, Identifiable {
        public let names: [String]          // percorsi relativi alla cartella di sistema, minuscoli
        public let size: Int64?
        public let known: [Known]
        public let note: String
        public var id: String { names.joined(separator: "|") }
    }

    public struct Console: Sendable, Identifiable {
        public let id: String               // cartella ES-DE
        public let emulator: String
        public let need: Need
        public let location: Location
        public let items: [Item]
        public let note: String
    }

    /// Dove cerca il BIOS l'emulatore.
    public enum Location: Sendable {
        case retroarchSystem                 // cartella "system" di RetroArch
        case folder(String)                  // cartella sul dispositivo
        case anyBIN4MB(String)               // PS2: qualsiasi .bin da 4 MB in quella cartella
        case eden                            // chiavi + firmware di Eden
        case nothing
    }

    static func k(_ m: String, _ l: String) -> Known { Known(md5: m, label: l) }

    public static let consoles: [Console] = [
        Console(id: "gba", emulator: L("RetroArch (mGBA) / PokeLock"), need: .optional, location: .retroarchSystem,
                items: [Item(names: ["gba_bios.bin"], size: 16384, known: [k("a860e8c0b6d573d191e4ec7db1b1e4f6", "GBA")], note: "")],
                note: L("Facoltativo: senza, mGBA usa un BIOS sostitutivo (la schermata di avvio GBA non compare).")),
        Console(id: "gb", emulator: L("RetroArch"), need: .optional, location: .retroarchSystem,
                items: [Item(names: ["gb_bios.bin"], size: 256, known: [k("32fbbd84168d3482956eb3c5051637f5", "DMG")], note: "")],
                note: L("Facoltativo.")),
        Console(id: "gbc", emulator: L("RetroArch"), need: .optional, location: .retroarchSystem,
                items: [Item(names: ["gbc_bios.bin"], size: 2304, known: [k("dbfce9db9deaa2567f6a84fde55f9680", "CGB")], note: "")],
                note: L("Facoltativo.")),
        Console(id: "nds", emulator: L("Watermelon DS / melonDS"), need: .optional, location: .retroarchSystem,
                items: [Item(names: ["bios7.bin"], size: 16384, known: [k("df692a80a5b1bc90728bc3dfc76cd948", "ARM7")], note: ""),
                        Item(names: ["bios9.bin"], size: 4096, known: [k("a392174eb3e572fed6447e956bde4b25", "ARM9")], note: ""),
                        Item(names: ["firmware.bin"], size: 262144, known: [], note: "")],
                note: L("Facoltativi: melonDS ha BIOS liberi integrati. Servono solo per il menu originale del DS o il Wi‑Fi.")),
        Console(id: "n3ds", emulator: L("Azahar"), need: .none, location: .nothing, items: [],
                note: L("Azahar non richiede BIOS per i giochi decrittati.")),
        Console(id: "psx", emulator: L("RetroArch (Beetle PSX / SwanStation)"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["scph5502.bin", "scph5501.bin", "scph5500.bin", "scph1001.bin", "scph7502.bin"], size: 524288,
                             known: [k("32736f17079d0b2b7024407c39bd3050", L("Europa (SCPH-5502)")),
                                     k("490f666e1afb15b7362b406ed1cea246", "USA (SCPH-5501)"),
                                     k("8dd7d5296a650fac7319bce665a6a53c", L("Giappone (SCPH-5500)")),
                                     k("924e392ed05558ffdb115408c263dccf", "USA (SCPH-1001)")], note: "")],
                note: L("Basta uno dei BIOS; per i giochi europei è meglio SCPH-5502.")),
        Console(id: "ps2", emulator: L("NetherSX2"), need: .required,
                location: .anyBIN4MB("/sdcard/Android/data/xyz.aethersx2.android/files/bios"), items: [],
                note: L("NetherSX2 usa i BIOS (file .bin da 4 MB) nella sua cartella bios.")),
        Console(id: "switch", emulator: L("Eden"), need: .required, location: .eden, items: [],
                note: L("Eden ha bisogno delle chiavi (prod.keys) e del firmware installato.")),
        Console(id: "segacd", emulator: L("RetroArch (Genesis Plus GX)"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["bios_cd_e.bin", "bios_cd_u.bin", "bios_cd_j.bin"], size: 131072,
                             known: [k("e66fa1dc5820d254611fdcdba0662372", L("Europa")), k("2efd74e3232ff260e371b99f84024f7f", "USA"),
                                     k("278a9397d192149e84e820ac621a8edd", L("Giappone"))], note: "")],
                note: L("Serve il BIOS della regione del gioco.")),
        Console(id: "saturn", emulator: L("RetroArch (Beetle Saturn / Yabause)"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["sega_101.bin", "mpr-17933.bin", "saturn_bios.bin"], size: 524288,
                             known: [k("85ec9ca47d8f6807718151cbcca8b964", L("Giappone")), k("3240872c70984b6cbfda1586cab68dbe", L("USA/Europa")),
                                     k("af5828fdff51384f99b3c4926be27762", L("Yabause"))], note: "")],
                note: ""),
        Console(id: "dreamcast", emulator: L("RetroArch (Flycast)"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["dc/dc_boot.bin"], size: 2097152, known: [k("e10c53c2f8b90bab96ead2d368858623", "Dreamcast")], note: ""),
                        Item(names: ["dc/dc_flash.bin"], size: 131072, known: [k("0a93f7940c455905bea6e392dfde92a4", "Dreamcast")], note: "")],
                note: L("Nella sottocartella dc/.")),
        Console(id: "pcenginecd", emulator: L("RetroArch (Beetle PCE)"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["syscard3.pce"], size: 262144, known: [k("38179df8f4ac870017db21ebcbf53114", "System Card 3")], note: "")],
                note: ""),
        Console(id: "fds", emulator: L("RetroArch"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["disksys.rom"], size: 8192, known: [k("ca30b50f880eb660a320674ed365ef7a", "Famicom Disk System")], note: "")],
                note: ""),
        Console(id: "atarilynx", emulator: L("RetroArch (Handy)"), need: .required, location: .retroarchSystem,
                items: [Item(names: ["lynxboot.img"], size: 512, known: [k("fcd403db69f54290b51035d82f835e7b", "Lynx")], note: "")],
                note: ""),
    ]

    /// Un file trovato sul dispositivo.
    public struct Found: Sendable, Hashable {
        public let path: String; public let size: Int64; public let md5: String?
        public init(path: String, size: Int64, md5: String?) { self.path = path; self.size = size; self.md5 = md5 }
    }

    public enum Status: Sendable, Equatable {
        case ok(String)          // nome della versione riconosciuta
        case unknownVersion      // presente con dimensione giusta, MD5 non in elenco
        case wrongSize(Int64)
        case missing
    }

    public struct ItemResult: Sendable, Identifiable {
        public let item: Item
        public let status: Status
        public let file: Found?
        public var id: String { item.id }
    }

    /// Valuta i file di una console. `files`: percorso relativo minuscolo → file.
    public static func evaluate(_ item: Item, files: [String: Found]) -> ItemResult {
        var best: ItemResult?
        for n in item.names {
            guard let f = files[n] else { continue }
            if let md5 = f.md5?.lowercased(), let kn = item.known.first(where: { $0.md5 == md5 }) {
                return ItemResult(item: item, status: .ok(kn.label), file: f)
            }
            let st: Status = (item.size == nil || item.size == f.size) ? .unknownVersion : .wrongSize(f.size)
            if best == nil || (st == .unknownVersion && best?.status != .unknownVersion) { best = ItemResult(item: item, status: st, file: f) }
        }
        return best ?? ItemResult(item: item, status: .missing, file: nil)
    }

    /// Riconosce un BIOS anche con un nome diverso (solo dall'MD5), es. "SCPH1001.BIN" maiuscolo o rinominato.
    public static func evaluateByHash(_ item: Item, all: [Found]) -> ItemResult? {
        for f in all {
            if let md5 = f.md5?.lowercased(), let kn = item.known.first(where: { $0.md5 == md5 }) {
                return ItemResult(item: item, status: .ok(kn.label + L(" · nome: ") + (f.path as NSString).lastPathComponent), file: f)
            }
        }
        return nil
    }
}
