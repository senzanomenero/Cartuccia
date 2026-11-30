import Testing
@testable import CartucciaCore

@Suite("Multi-disco")
struct MultiDiscTests {
    @Test func discTags() {
        #expect(MultiDisc.disc(of: "Final Fantasy VII (Europe) (Disc 2).chd")! == ("Final Fantasy VII (Europe)", 2))
        #expect(MultiDisc.disc(of: "Metal Gear Solid (Disk 1 of 2).cue")?.number == 1)
        #expect(MultiDisc.disc(of: "Shenmue [CD3].gdi")?.number == 3)
        #expect(MultiDisc.disc(of: "Riven (Disc B).iso")?.number == 2)
        #expect(MultiDisc.disc(of: "Crash Bandicoot (Europe).cue") == nil)
    }

    @Test func plansPlaylists() {
        let files = ["FF7 (Europe) (Disc 1).cue", "FF7 (Europe) (Disc 1).bin", "FF7 (Europe) (Disc 3).cue",
                     "FF7 (Europe) (Disc 2).cue", "FF7 (Europe) (Disc 2).bin", "FF7 (Europe) (Disc 3).bin",
                     "Solo (Disc 1).chd", "MGS (Disc 1).chd", "MGS (Disc 2).chd", "MGS.m3u"]
        let p = MultiDisc.plan(files: files)
        #expect(p.count == 1)   // Solo ha un disco, MGS ha già la playlist
        #expect(p[0].name == "FF7 (Europe).m3u")
        #expect(p[0].discs == ["FF7 (Europe) (Disc 1).cue", "FF7 (Europe) (Disc 2).cue", "FF7 (Europe) (Disc 3).cue"])
        #expect(p[0].text(prefix: "FF7/") == "FF7/FF7 (Europe) (Disc 1).cue\nFF7/FF7 (Europe) (Disc 2).cue\nFF7/FF7 (Europe) (Disc 3).cue\n")
    }
}

@Suite("Seriale PlayStation")
struct SerialTests {
    @Test func fromSystemCnf() {
        #expect(PlayStationSerial.from(systemCnf: "BOOT2 = cdrom0:\\SLES_525.41;1\r\nVER = 1.03\r\n") == "SLES-52541")
        #expect(PlayStationSerial.from(systemCnf: "BOOT = cdrom:\\SCES_009.67;1") == "SCES-00967")
        #expect(PlayStationSerial.from(systemCnf: "VMODE = PAL") == nil)
    }
}
