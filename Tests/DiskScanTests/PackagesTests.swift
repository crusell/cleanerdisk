import Testing
@testable import DiskScan

struct PackagesTests {
    private func isPackage(_ name: String) -> Bool {
        Array(name.utf8).withUnsafeBufferPointer { Packages.isPackage($0) }
    }

    @Test func knownExtensionsArePackages() {
        #expect(isPackage("Photos Library.photoslibrary"))
        #expect(isPackage("Safari.APP"))
        #expect(isPackage("Report.pages"))
        #expect(!isPackage("Projects"))
        #expect(!isPackage(".app"))
        #expect(!isPackage("version.1.2"))
    }
}
