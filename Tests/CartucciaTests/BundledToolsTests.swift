import Testing
@testable import CartucciaCore

@Suite struct BundledToolsTests {
    let bin = "/App/Cartuccia.app/Contents/Resources/bin"
    let sys = ["/opt/homebrew/bin", "/usr/local/bin"]

    @Test func bundleWinsOverSystem() {
        let present: Set = ["\(bin)/7zz", "/opt/homebrew/bin/7zz"]
        #expect(BundledTools.resolve(["7zz", "7z"], bundleBin: bin, systemDirs: sys, isExecutable: present.contains)
                == "\(bin)/7zz")
    }

    @Test func bundleWinsEvenOverPreferredSystemName() {
        // 7z nel pacchetto batte 7zz di Homebrew: il pacchetto viene prima di qualsiasi nome
        let present: Set = ["\(bin)/7z", "/opt/homebrew/bin/7zz"]
        #expect(BundledTools.resolve(["7zz", "7z"], bundleBin: bin, systemDirs: sys, isExecutable: present.contains)
                == "\(bin)/7z")
    }

    @Test func fallsBackToSystemWhenBundleMissing() {
        let present: Set = ["/usr/local/bin/7z", "/opt/homebrew/bin/7zz"]
        #expect(BundledTools.resolve(["7zz", "7z"], bundleBin: bin, systemDirs: sys, isExecutable: present.contains)
                == "/opt/homebrew/bin/7zz")
        #expect(BundledTools.resolve(["7zz", "7z"], bundleBin: nil, systemDirs: sys, isExecutable: present.contains)
                == "/opt/homebrew/bin/7zz")
    }

    @Test func nothingFound() {
        #expect(BundledTools.resolve(["7zz"], bundleBin: bin, systemDirs: sys, isExecutable: { _ in false }) == nil)
    }

    @Test func bundledDetection() {
        #expect(BundledTools.isBundled("\(bin)/7zz", bundleBin: bin))
        #expect(!BundledTools.isBundled("/opt/homebrew/bin/7zz", bundleBin: bin))
        #expect(!BundledTools.isBundled("/opt/homebrew/bin/7zz", bundleBin: nil))
    }
}
