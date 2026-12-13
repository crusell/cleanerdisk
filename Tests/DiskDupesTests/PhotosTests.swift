import Darwin
import DiskCore
import Foundation
import Synchronization
import Testing
import Vision
@testable import DiskDupes

/// Serialized so the memory test measures only itself.
@Suite(.serialized)
struct PhotosTests {
    static let fixture: String = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CleanerDiskPhotosTests").path
        try! PhotoFixture.make(in: folder, scenes: 8, secondShots: 4, unrelated: 6, width: 1600)
        return folder
    }()

    @Test func thresholdsMatchTheNewestVisionRevision() {
        // PLAN risk 4: a newer revision changes distances. Recalibrate (docs/similar-photos.md), then update `revision`.
        #expect(GenerateImageFeaturePrintRequest.supportedRevisions.max() == SimilarPhotos.revision)
        #expect(SimilarPhotos.threshold(.stricter) < SimilarPhotos.threshold(.balanced))
        #expect(SimilarPhotos.threshold(.balanced) < SimilarPhotos.threshold(.looser))
    }

    @Test func fixtureGroupsAtLooserEqualTheExpectedFile() async throws {
        let files = SimilarPhotos.files(in: Self.fixture)
        #expect(files.count == 58) // 8 scenes × 6, 4 second shots, 6 unrelated
        let photos = try await SimilarPhotos.analyse(files)
        #expect(photos.count == files.count)
        // Looser covers the fixture's 5 % crop; Balanced leaves some crops out, on purpose (docs/similar-photos.md).
        let groups = SimilarPhotos.group(photos, match: .looser)
        let comparison = try PhotoBench.compare(groups, folder: Self.fixture)
        #expect(comparison.missing == 0)
        #expect(comparison.extra == 0)
        for group in groups {
            #expect(group.photos[0].pixels == group.photos.map(\.pixels).max())
            #expect(group.frees == group.photos.dropFirst().reduce(0) { $0 + $1.size })
        }
    }

    @Test func datalessFilesAreNeverOpened() async throws {
        let files = SimilarPhotos.files(in: Self.fixture)
        var cloud = files[0]
        cloud.flags.insert(.dataless) // the file is really on disk; only the flag says it is in the cloud
        let opened = Mutex<[String]>([])
        let read = try await SimilarPhotos.readAll([cloud] + files.dropFirst(), progress: nil) { file -> String? in
            opened.withLock { $0.append(file.path) }
            return file.path
        }
        #expect(!opened.withLock { $0 }.contains(cloud.path))
        #expect(read.count == files.count - 1)
    }

    @Test func cloudRootsPackagesAndSmallFilesAreSkipped() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("PhotosHome-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let photo = Self.fixture + "/p0000-original.jpg"
        for folder in ["Pictures/Library.photoslibrary/originals", "Library/CloudStorage/OneDrive-Personal",
                       "Library/Mobile Documents/com~apple~CloudDocs", "Pictures/kept", ".hidden"] {
            try FileManager.default.createDirectory(atPath: "\(home)/\(folder)", withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: photo, toPath: "\(home)/\(folder)/photo.jpg")
        }
        FileManager.default.createFile(atPath: "\(home)/Pictures/kept/tiny.jpg", contents: Data(count: 1000))
        try FileManager.default.createSymbolicLink(atPath: "\(home)/Pictures/kept/link.jpg", withDestinationPath: photo)

        let found = SimilarPhotos.files(in: home).map(\.path)
        #expect(found.count == 1 && found[0].hasSuffix("/Pictures/kept/photo.jpg"), "\(found)")
        #expect(SimilarPhotos.isCloudPath("/System/Volumes/Data/Users/a/Library/CloudStorage/Dropbox/a.jpg"))
        #expect(SimilarPhotos.isCloudPath("/Users/a/Library/Mobile Documents"))
        #expect(!SimilarPhotos.isCloudPath("/Users/a/Library/CloudStorageX/a.jpg"))
        #expect(!SimilarPhotos.isEligible(PhotoFile(path: "/Users/a/Library/Mobile Documents/x/a.jpg", size: 1 << 20)))
        #expect(SimilarPhotos.isEligible(PhotoFile(path: "/Users/a/Pictures/a.heic", size: 1 << 20)))
    }

    @Test func cancellingStopsTheSearch() async throws {
        let files = SimilarPhotos.files(in: Self.fixture)
        let task = Task { try await SimilarPhotos.analyse(files) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func chainsAreSplitAtTheKeeper() {
        // A is 0.3 from B, B is 0.3 from C, A is 0.6 from C. Looser (0.36) links all three, but C is too far from A.
        func photo(_ name: String, step: Int8, pixels: Int) -> Photo {
            var values = [Int8](repeating: 0, count: 768)
            values[0] = step * 30
            return Photo(path: "/x/\(name).jpg", size: 100_000, pixelWidth: pixels, pixelHeight: 1, captureDate: .distantPast,
                         hash: 0, print: QuantisedPrint(values: values, scale: 0.01))
        }
        let groups = SimilarPhotos.group([photo("c", step: 2, pixels: 10), photo("a", step: 0, pixels: 30), photo("b", step: 1, pixels: 20)],
                                         match: .looser)
        #expect(groups.count == 1)
        #expect(groups[0].photos.map(\.path) == ["/x/a.jpg", "/x/b.jpg"])
        #expect(groups[0].keeperReason == .mostPixels)
        // 0.3 apart is another shot of the scene in real photos: not similar at Balanced.
        #expect(SimilarPhotos.group([photo("a", step: 0, pixels: 30), photo("b", step: 1, pixels: 20)], match: .balanced).isEmpty)
    }

    @Test func keeperRuleOrder() {
        let print = QuantisedPrint(values: [1], scale: 1)
        let base = Photo(path: "/a/long/path.jpg", size: 10, pixelWidth: 10, pixelHeight: 10, captureDate: Date(timeIntervalSince1970: 100),
                         hash: 0, print: print)
        var other = base
        other.pixelWidth = 11
        #expect(SimilarPhotos.keeps(other, over: base) && SimilarPhotos.reason(other, over: base) == .mostPixels)
        other = base
        other.size = 11
        #expect(SimilarPhotos.keeps(other, over: base) && SimilarPhotos.reason(other, over: base) == .largestFile)
        other = base
        other.captureDate = Date(timeIntervalSince1970: 50)
        #expect(SimilarPhotos.keeps(other, over: base) && SimilarPhotos.reason(other, over: base) == .earliestCapture)
        other = base
        other.path = "/b.jpg"
        #expect(SimilarPhotos.keeps(other, over: base) && SimilarPhotos.reason(other, over: base) == .shortestPath)
    }

    @Test func memoryFor100kPrintsIsUnder150MB() {
        let before = footprint()
        var random = SystemRandomNumberGenerator()
        let start = Date(timeIntervalSince1970: 0)
        let photos = (0..<100_000).map { i in
            Photo(path: String(format: "/Users/someone/Pictures/2024/IMG_%06d.HEIC", i), size: 3_000_000, pixelWidth: 4032,
                  pixelHeight: 3024, captureDate: start.addingTimeInterval(Double(i) * 300), hash: random.next(),
                  print: QuantisedPrint(values: [Int8](unsafeUninitializedCapacity: 768) { buffer, count in
                      arc4random_buf(buffer.baseAddress, 768)
                      count = 768
                  }, scale: 0.001))
        }
        let groups = SimilarPhotos.group(photos, match: .balanced)
        let used = Double(footprint() - before) / 1_048_576
        print("100,000 prints: \(Int(used)) MB, \(groups.count) groups")
        #expect(used < 150)
    }

    private func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int64(info.phys_footprint)
    }

    /// `CLEANERDISK_BENCH_PHOTOS=<folder> swift test -c release -Xswiftc -enable-testing --filter benchPhotos`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLEANERDISK_BENCH_PHOTOS"] != nil))
    func benchPhotos() async throws {
        let folder = ProcessInfo.processInfo.environment["CLEANERDISK_BENCH_PHOTOS"]!
        let result = try await PhotoBench.run(folder: folder)
        print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self))
        if ProcessInfo.processInfo.environment["CLEANERDISK_CALIBRATE"] != nil {
            let calibration = try await PhotoBench.calibrate(folder: folder)
            print(String(decoding: try JSONSerialization.data(withJSONObject: calibration, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self))
        }
    }
}
