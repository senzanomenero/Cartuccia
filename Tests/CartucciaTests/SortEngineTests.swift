import Foundation
import Testing
@testable import CartucciaCore

@Suite("Motore di smistamento")
struct SortEngineTests {
    // Cartelle come su un Thor (nomi ES-DE ed estensioni da systeminfo.txt).
    let thor: [DestinationFolder] = [
        DestinationFolder(name: "gba", fullName: "Nintendo Game Boy Advance", extensions: ["agb", "bin", "gb", "gba", "gbc", "zip"]),
        DestinationFolder(name: "gb", fullName: "Nintendo Game Boy", extensions: ["gb", "zip"]),
        DestinationFolder(name: "nds", fullName: "Nintendo DS", extensions: ["nds", "zip"]),
        DestinationFolder(name: "n3ds", fullName: "Nintendo 3DS", extensions: ["3ds", "cci", "cia"]),
        DestinationFolder(name: "psx", fullName: "Sony PlayStation", extensions: ["bin", "cue", "chd", "pbp"]),
        DestinationFolder(name: "psp", fullName: "Sony PSP", extensions: ["iso", "cso", "pbp"]),
        DestinationFolder(name: "megadrive", fullName: "Sega Mega Drive", extensions: ["md", "gen", "bin"]),
        DestinationFolder(name: "genesis", fullName: "Sega Genesis", extensions: ["md", "gen", "bin"]),
        DestinationFolder(name: "amiga", fullName: "Commodore Amiga", extensions: ["adf", "hdf", "lha"]),
        DestinationFolder(name: "c64", fullName: "Commodore 64", extensions: ["d64", "t64", "prg"]),
        DestinationFolder(name: "atari800", fullName: "Atari 800", extensions: ["atr", "xex", "prg"]),
    ]

    func engine(_ memory: SortMemory = SortMemory()) -> SortEngine {
        SortEngine(rules: .default, folders: thor, memory: memory)
    }

    @Test func recognizedExtension() {
        let d = engine().decide(detection: Detection(candidates: ["gba"]), fileExtension: "gba", sourceFolderPath: "/Users/x/Download")
        #expect(d.folder == "gba")
        #expect(d.reason == .recognized)
        #expect(d.isCertain)
        #expect(!d.isNewFolder)
    }

    @Test func newFolderWhenMissing() {
        let d = engine().decide(detection: Detection(candidates: ["n64"]), fileExtension: "z64", sourceFolderPath: nil)
        #expect(d.folder == "n64")
        #expect(d.isNewFolder)
    }

    @Test func preferExactIdOverAlias() {
        // Sul Thor esistono sia "megadrive" sia "genesis": si usa la cartella che si chiama come l'id.
        let d = engine().decide(detection: Detection(candidates: ["megadrive"]), fileExtension: "md", sourceFolderPath: nil)
        #expect(d.folder == "megadrive")
    }

    @Test func ambiguousResolvedBySourceFolder() {
        let d = engine().decide(detection: Detection(candidates: ["psx", "psp"]), fileExtension: "pbp",
                                sourceFolderPath: "/Users/x/ROM/psp")
        #expect(d.folder == "psp")
        #expect(d.reason == .sourceFolder)
        #expect(!d.isCertain)  // va mostrato come "da controllare"
        #expect(d.alternatives.contains("psx"))
    }

    @Test func ambiguousUnresolved() {
        let d = engine().decide(detection: Detection(candidates: ["psx", "psp"]), fileExtension: "pbp",
                                sourceFolderPath: "/Users/x/Download")
        #expect(d.folder == "")
        #expect(Set(d.alternatives) == ["psx", "psp"])
    }

    @Test func destinationCatalogFallback() {
        // .adf non è nelle regole, ma la cartella amiga del Thor lo dichiara.
        let d = engine().decide(detection: Detection(candidates: []), fileExtension: "adf", sourceFolderPath: nil)
        #expect(d.folder == "amiga")
        #expect(d.reason == .destinationCatalog)
        #expect(d.isCertain)
    }

    @Test func destinationCatalogAmbiguous() {
        let e = engine()
        let d = e.decide(detection: Detection(candidates: []), fileExtension: "prg", sourceFolderPath: nil)
        #expect(d.folder == "")
        #expect(Set(d.alternatives) == ["c64", "atari800"])
        let d2 = e.decide(detection: Detection(candidates: []), fileExtension: "prg", sourceFolderPath: "/x/C64")
        #expect(d2.folder == "c64")
    }

    @Test func genericExtensionsDoNotUseCatalog() {
        let d = engine().decide(detection: Detection(candidates: []), fileExtension: "zip", sourceFolderPath: nil)
        #expect(d.folder == "")
    }

    @Test func rememberedChoices() {
        let mem = SortMemory(byExtension: ["pbp": "psp"], bySourceFolder: ["/Users/x/ps1": "psx"])
        let e = engine(mem)
        let a = e.decide(detection: Detection(candidates: ["psx", "psp"]), fileExtension: "pbp", sourceFolderPath: "/Users/x/Download")
        #expect(a.folder == "psp" && a.reason == .remembered && a.isCertain)
        // La cartella di origine ha la precedenza sull'estensione.
        let b = e.decide(detection: Detection(candidates: ["psx", "psp"]), fileExtension: "pbp", sourceFolderPath: "/Users/x/ps1")
        #expect(b.folder == "psx")
    }

    @Test func folderForSystem() {
        let e = engine()
        #expect(e.folder(forSystem: "gba") == "gba")
        #expect(e.folder(forSystem: "snes") == "snes")       // non esiste: verrà creata
        #expect(e.folder(forSystem: "megadrive") == "megadrive")
    }

    @Test func onlyCompatibleFolderIsToCheck() {
        let e = SortEngine(rules: .default, folders: [DestinationFolder(name: "psp")])
        let d = e.decide(detection: Detection(candidates: ["psx", "psp"]), fileExtension: "pbp", sourceFolderPath: nil)
        #expect(d.folder == "psp" && d.reason == .onlyFolder)
        #expect(!d.isCertain)
    }

    @Test func sourceFolderOnlyFallback() {
        let d = engine().decide(detection: Detection(candidates: []), fileExtension: "xyz",
                                sourceFolderPath: "/Users/x/Game Boy Advance")
        #expect(d.folder == "gba")
    }
}
