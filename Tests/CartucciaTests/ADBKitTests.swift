import Foundation
import Testing
@testable import ADBKit

@Suite("ADBKit parsing")
struct ADBParsingTests {
    @Test func onlyTheThorIsAccepted() {
        let l = ADBDevice.parseList("""
        a1b2c3d4 device usb:1 product:kalama model:AYN_Thor device:kalama transport_id:1
        192.168.1.50:5555 device product:tv model:TV_BOX device:tv transport_id:2
        e5f6 unauthorized usb:2 transport_id:3
        192.168.1.60:5555 offline transport_id:4
        """)
        #expect(l.map { $0.mayBeThor() } == [true, false, true, false])
        #expect(l[3].mayBeThor(knownAddress: "192.168.1.60:5555"))
        #expect(!l[1].mayBeThor(knownAddress: "192.168.1.50:5555"))
    }

    @Test func devicesList() {
        let text = """
        List of devices attached
        a1b2c3d4               device usb:1048576X product:kalama model:AYN_Thor device:kalama transport_id:1
        emulator-5554          unauthorized transport_id:2
        ABC123                 no permissions (missing udev rules); see [http://developer.android.com/tools/device.html] usb:1-1 transport_id:3
        """
        let d = ADBDevice.parseList(text)
        #expect(d.count == 3)
        #expect(d[0].serial == "a1b2c3d4")
        #expect(d[0].isReady)
        #expect(d[0].displayName == "AYN Thor")
        #expect(d[0].transportID == "1")
        #expect(d[1].state == .unauthorized)
        #expect(d[2].state == .noPermissions)
        #expect(d[2].transportID == "3")
    }

    @Test func emptyList() {
        #expect(ADBDevice.parseList("").isEmpty)
        #expect(ADBDevice.parseList("List of devices attached\n\n").isEmpty)
    }

    @Test func dfParsing() throws {
        let text = """
        Filesystem     1K-blocks      Used Available Use% Mounted on
        /dev/fuse      487657344 146073408 341452800  30% /storage/emulated
        """
        let s = try ADBClient.parseDF(text, mountPoint: "/sdcard")
        #expect(s.total == 487657344 * 1024)
        #expect(s.free == 341452800 * 1024)
        #expect(abs(s.usedFraction - 0.2995) < 0.001)
    }

    @Test func quoting() {
        #expect(AndroidShell.quote("Pokémon 'Smeraldo'.gba") == "'Pokémon '\\''Smeraldo'\\''.gba'")
        #expect(RemotePath.join("/sdcard/ROMs", "gba") == "/sdcard/ROMs/gba")
        #expect(RemotePath.join("/", "sdcard") == "/sdcard")
        #expect(RemotePath.parent("/sdcard/ROMs/gba") == "/sdcard/ROMs")
        #expect(RemotePath.parent("/sdcard") == "/")
    }

    @Test func entryKind() {
        let dir = RemoteEntry(name: "gba", path: "/sdcard/ROMs/gba", mode: 0o040771, size: 3452, modified: .now)
        let file = RemoteEntry(name: "a.GBA", path: "/x/a.GBA", mode: 0o100660, size: 1, modified: .now)
        #expect(dir.isDirectory)
        #expect(file.kind == .file)
        #expect(file.fileExtension == "gba")
    }

    @Test func errorMessagesAreItalian() {
        #expect(ADBError.failed("device unauthorized.\nThis adb server's $ADB_VENDOR_KEYS is not set")
            .errorDescription!.contains("Consenti"))
        #expect(ADBError.remote(path: "/x", errno: 28).errorDescription!.contains("Spazio esaurito"))
    }
}

@Test func protectedPathsAreNeverDeleted() {
    for p in ["/", "", "/sdcard", "/sdcard/", "/SDCARD/ROMs", "/sdcard/roms/", "/sdcard/Android", "/sdcard/Android/data",
              "/storage/emulated/0/DCIM", "/storage/1A2B-3C4D", "/storage/1A2B-3C4D/ROMs", "/data", "/system",
              "/sdcard/Cocoon", "/sdcard/RetroArch", "/sdcard/../data", "/sdcard/*"] {
        #expect(ADBClient.isProtected(p), "dovrebbe essere protetto: \(p)")
    }
    for p in ["/sdcard/ROMs/gba/Gioco.gba", "/sdcard/ROMs/switch", "/sdcard/Android/data/com.app/cache",
              "/sdcard/Download/file.apk", "/sdcard/CartucciaTmp", "/storage/1A2B-3C4D/ROMs/psx/disco.chd"] {
        #expect(!ADBClient.isProtected(p), "non dovrebbe essere protetto: \(p)")
    }
}
