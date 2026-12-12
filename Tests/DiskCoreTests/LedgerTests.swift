import Foundation
import Testing
import DiskCore

@Suite struct LedgerTests {
    func sum(_ l: Ledger) -> UInt64 { l.found + l.notRead + l.otherVolumes + l.free }

    @Test func typicalStartupDisk() {
        let gb: UInt64 = 1_000_000_000
        let volume = VolumeFigures(capacity: 994 * gb, available: 212 * gb, availableForImportantUsage: 230 * gb,
                                   used: 700 * gb)
        let l = Ledger(volume: volume, scanned: 650 * gb)
        #expect(l.free == 212 * gb)
        #expect(l.found == 650 * gb)
        #expect(l.notRead == 50 * gb)
        #expect(l.otherVolumes == 82 * gb)
        #expect(l.purgeable == 18 * gb)
        #expect(l.countedTwice == 0)
        #expect(sum(l) == l.capacity)
    }

    @Test func scannedMoreThanUsed() {
        let l = Ledger(volume: VolumeFigures(capacity: 1000, available: 300, availableForImportantUsage: 300, used: 500),
                       scanned: 620)
        #expect(l.found == 500)
        #expect(l.notRead == 0)
        #expect(l.countedTwice == 120)
        #expect(sum(l) == 1000)
    }

    @Test func overlappingFiguresStillAddUp() {
        // Free and used taken at different moments can exceed the capacity.
        let l = Ledger(volume: VolumeFigures(capacity: 1000, available: 600, availableForImportantUsage: 500, used: 500),
                       scanned: 450)
        #expect(l.free == 600)
        #expect(l.found == 400)
        #expect(l.otherVolumes == 0)
        #expect(l.purgeable == 0)
        #expect(sum(l) == 1000)
    }

    @Test func sumsToCapacityForEveryCombination() {
        let values: [UInt64] = [0, 1, 250, 499, 500, 501, 999, 1000, 1001, 5000]
        for available in values {
            for important in values {
                for used in values {
                    for scanned in values {
                        let v = VolumeFigures(capacity: 1000, available: available, availableForImportantUsage: important,
                                              used: used)
                        let l = Ledger(volume: v, scanned: scanned)
                        #expect(sum(l) == 1000)
                        #expect(l.found + l.countedTwice == scanned)
                        #expect(l.purgeable <= l.found + l.notRead)
                    }
                }
            }
        }
    }
}

@Suite struct FormatTests {
    @Test func bytesUseDecimalUnits() {
        let uk = Locale(identifier: "en_GB")
        #expect(Format.bytes(212_000_000_000, locale: uk) == "212 GB")
        #expect(Format.bytes(1_500_000, locale: uk) == "1.5 MB")
    }

    @Test func percentages() {
        #expect(Format.percent(31, of: 100) == "31%")
        #expect(Format.percent(1, of: 1000) == "<1%")
        #expect(Format.percent(0, of: 1000) == "0%")
        #expect(Format.percent(5, of: 0) == "0%")
        #expect(Format.percent(1000, of: 1000) == "100%")
        #expect(Format.percent(996, of: 1000) == ">99%")
    }
}
