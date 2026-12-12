import Foundation

/// `--bench-photos <folder>` (PLAN 7) and the threshold calibration (docs/similar-photos.md). The app's Bench calls
/// `run` and prints the result as one JSON line.
public enum PhotoBench {
    /// Makes fixture `photos-2k` in `folder` if it has no `expected.json`, then times `analyse` and `group` at Balanced
    /// and compares the groups with the expected file.
    public static func run(folder: String) async throws -> [String: Any] {
        if !FileManager.default.fileExists(atPath: folder + "/expected.json") {
            try PhotoFixture.make(in: folder, scenes: 300, secondShots: 100, unrelated: 100)
        }
        let files = SimilarPhotos.files(in: folder)
        let start = ContinuousClock.now
        let photos = try await SimilarPhotos.analyse(files)
        let analysed = (ContinuousClock.now - start) / .seconds(1)
        let groupStart = ContinuousClock.now
        let groups = SimilarPhotos.group(photos, match: .balanced)
        let grouped = (ContinuousClock.now - groupStart) / .seconds(1)
        let comparison = try compare(groups, folder: folder)
        var steps: [String: Any] = [:]
        for match in [Match.stricter, .looser] {
            let other = try compare(SimilarPhotos.group(photos, match: match), folder: folder)
            steps["\(match)"] = ["missing_groups": other.missing, "extra_groups": other.extra]
        }
        return [
            "other_steps": steps,
            "photos": photos.count,
            "analyse_s": analysed,
            "group_s": grouped,
            "photos_per_s": Double(photos.count) / (analysed + grouped),
            "groups": groups.count,
            "missing_groups": comparison.missing,
            "extra_groups": comparison.extra,
            "groups_equal_expected": comparison.missing == 0 && comparison.extra == 0,
        ]
    }

    /// Expected groups not found, and groups found that are not expected.
    static func compare(_ groups: [PhotoGroup], folder: String) throws -> (missing: Int, extra: Int) {
        let found = Set(groups.map { Set($0.photos.map { ($0.path as NSString).lastPathComponent }) })
        let expected = Set(try PhotoFixture.expected(in: folder).map(Set.init))
        return (expected.subtracting(found).count, found.subtracting(expected).count)
    }

    /// Every pair of photos in `folder` scored at a range of thresholds: pair precision and recall against the expected
    /// groups, the largest distance per kind of copy, the smallest between photos that must not group, and how far the
    /// 8-bit prints stray from the original floats.
    public static func calibrate(folder: String) async throws -> [String: Any] {
        let files = SimilarPhotos.files(in: folder)
        let reads = try await SimilarPhotos.readAll(files, progress: nil) { try await PhotoReader.read($0) }
        let names = reads.map { ($0.photo.path as NSString).lastPathComponent }
        var groupOf: [String: Int] = [:]
        for (g, members) in try PhotoFixture.expected(in: folder).enumerated() { for m in members { groupOf[m] = g } }

        var pairs: [(float: Float, quantised: Float, same: Bool, kind: String)] = []
        for a in reads.indices {
            for b in reads.indices where b > a {
                let float = zip(reads[a].floats, reads[b].floats).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
                let same = groupOf[names[a]] != nil && groupOf[names[a]] == groupOf[names[b]]
                let kind = same ? variant(names[a]) + "/" + variant(names[b])
                    : names[a].prefix(5) == names[b].prefix(5) ? "second shot" : "unrelated"
                pairs.append((float, reads[a].photo.print.distance(to: reads[b].photo.print), same, kind))
            }
        }

        var thresholds: [[String: Any]] = []
        for step in 1...20 {
            let t = Float(step) * 0.05
            let positive = pairs.filter { $0.quantised < t }
            let truePositive = positive.filter(\.same).count
            let flips = pairs.filter { ($0.float < t) != ($0.quantised < t) }.count
            thresholds.append(["threshold": t, "precision": positive.isEmpty ? 1 : Double(truePositive) / Double(positive.count),
                               "recall": Double(truePositive) / Double(max(1, pairs.filter(\.same).count)),
                               "quantisation_flips": flips])
        }
        // Grouping checks every member against the keeper, so this is the distance Balanced must cover.
        var toKeeper: Float = 0
        let byName = Dictionary(uniqueKeysWithValues: zip(names, reads.map(\.photo)))
        for members in try PhotoFixture.expected(in: folder) {
            let photos = members.compactMap { byName[$0] }
            let keeper = photos.min { SimilarPhotos.keeps($0, over: $1) }!
            toKeeper = max(toKeeper, photos.map { keeper.print.distance(to: $0.print) }.max()!)
        }
        var largest: [String: Float] = [:]
        for pair in pairs where pair.same { largest[pair.kind] = max(largest[pair.kind] ?? 0, pair.quantised) }
        return [
            "photos": reads.count,
            "elements": reads.first?.floats.count ?? 0,
            "thresholds": thresholds,
            "largest_same_by_kind": largest,
            "largest_to_keeper": toKeeper,
            "smallest_second_shot": pairs.filter { $0.kind == "second shot" }.map(\.quantised).min() ?? -1,
            "smallest_unrelated": pairs.filter { $0.kind == "unrelated" }.map(\.quantised).min() ?? -1,
            "largest_quantisation_error": pairs.map { abs($0.float - $0.quantised) }.max() ?? 0,
        ]
    }

    private static func variant(_ name: String) -> String {
        String(name.dropFirst(6).prefix { $0 != "." })
    }
}
