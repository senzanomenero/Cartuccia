import Foundation
import Testing
@testable import CartucciaCore

@Suite("App del Thor")
struct ApkResourcesTests {
    @Test func playVersion() {
        let a = #"…,[[["70.877"]],[[[33]],[[[33,"13"]]]],…"#
        #expect(PlayStore.version(html: a) == "70.877")
        let b = #"xx [[["354.12 - Stable"]] yy"#
        #expect(PlayStore.version(html: b) == "354.12 - Stable")
        #expect(PlayStore.version(html: "Varies with device") == nil)
    }

    @Test func bitmapNames() {
        #expect(ApkResources.isBitmap("res/ilG.png"))
        #expect(ApkResources.isBitmap("res/mipmap-xxxhdpi-v4/ic_launcher.WEBP"))
        #expect(!ApkResources.isBitmap("res/BWP.xml"))
    }
}
