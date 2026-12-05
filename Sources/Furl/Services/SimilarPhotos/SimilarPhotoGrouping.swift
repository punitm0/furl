import Foundation

/// The cheap facts about one image: enough to decide which pairs are worth a Vision comparison.
struct PhotoFingerprint: Sendable, Hashable, Codable {
    var pixelWidth: Int
    var pixelHeight: Int
    var captureDate: Date?
    /// 64-bit difference hash of a 9×8 greyscale copy.
    var dHash: UInt64
    var sharpness: Double

    var aspect: Double {
        guard pixelWidth > 0, pixelHeight > 0 else { return 1 }
        // Orientation-free: a portrait re-save of a landscape shot still pairs up.
        return Double(max(pixelWidth, pixelHeight)) / Double(min(pixelWidth, pixelHeight))
    }
}

/// Pure grouping rules for Similar photos. Distances come from outside (Vision in the app, a table in
/// tests), so the rules can be checked without any images.
enum SimilarPhotoGrouping {
    struct Thresholds: Sendable {
        /// At or below this distance to the keeper a photo is "very close" and ticked.
        var strict: Float
        /// At or below this two photos are similar at all (Review chip when above `strict`).
        var loose: Float

        /// Calibrated for `VNGenerateImageFeaturePrintRequestRevision2` on real photos: JPEG/HEIC re-saves
        /// and resizes measured 0.08–0.16, an 8% crop 0.21–0.24, two shots of one scene a few minutes apart
        /// 0.70–0.76, unrelated photos 0.95–1.2. So re-saves are ticked, crops and edits get Review.
        static let featurePrintV2 = Thresholds(strict: 0.2, loose: 0.45)
    }

    /// Pre-filter limits. Two photos are compared only if their shapes match and they were taken close
    /// together or their tiny hashes are close.
    static let aspectTolerance = 0.06
    static let burstWindow: TimeInterval = 120
    static let maxHashDistance = 20

    static func hashDistance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }

    /// Index pairs (i < j) worth comparing with Vision. Sorted by aspect ratio so only neighbours with a
    /// matching shape are looked at.
    static func candidatePairs(_ prints: [PhotoFingerprint]) -> [(Int, Int)] {
        let order = prints.indices.sorted { prints[$0].aspect < prints[$1].aspect }
        var pairs: [(Int, Int)] = []
        for (position, i) in order.enumerated() {
            let a = prints[i]
            var next = position + 1
            while next < order.count {
                let j = order[next]
                let b = prints[j]
                if b.aspect - a.aspect > aspectTolerance * a.aspect { break }
                next += 1
                let closeInTime: Bool = {
                    guard let ta = a.captureDate, let tb = b.captureDate else { return false }
                    return abs(ta.timeIntervalSince(tb)) <= burstWindow
                }()
                if closeInTime || hashDistance(a.dHash, b.dHash) <= maxHashDistance {
                    pairs.append((min(i, j), max(i, j)))
                }
            }
        }
        return pairs
    }

    /// Groups of indices joined by pairs whose distance is at most `thresholds.loose`. Groups of one are
    /// dropped. `distance` returns nil when it can't compare (that pair is ignored).
    static func components(count: Int, pairs: [(Int, Int)], thresholds: Thresholds,
                           distance: (Int, Int) -> Float?) -> [[Int]] {
        var parent = Array(0..<count)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        for (i, j) in pairs {
            guard let d = distance(i, j), d <= thresholds.loose else { continue }
            let ri = find(i), rj = find(j)
            if ri != rj { parent[max(ri, rj)] = min(ri, rj) }
        }
        var byRoot: [Int: [Int]] = [:]
        for i in 0..<count { byRoot[find(i), default: []].append(i) }
        return byRoot.values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// The photo to keep: most pixels, then sharpest, then newest, then shortest path (stable).
    static func keeper(of photos: [SimilarPhoto]) -> SimilarPhoto? {
        photos.min { a, b in
            if a.pixels != b.pixels { return a.pixels > b.pixels }
            if a.sharpness != b.sharpness { return a.sharpness > b.sharpness }
            let da = a.bestDate ?? .distantPast, db = b.bestDate ?? .distantPast
            if da != db { return da > db }
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            return a.path < b.path
        }
    }

    /// Builds the group for one component: picks the keeper and rates every other photo by its distance
    /// to the keeper. Photos that only joined through a chain and sit far from the keeper are left out;
    /// returns nil if nothing but the keeper is left.
    static func makeGroup(_ photos: [SimilarPhoto], thresholds: Thresholds,
                          distance: (SimilarPhoto, SimilarPhoto) -> Float?) -> SimilarPhotoGroup? {
        guard let keeper = keeper(of: photos) else { return nil }
        var matches: [String: SimilarMatch] = [keeper.path: .keeper]
        var kept = [keeper]
        for photo in photos where photo.path != keeper.path {
            guard let d = distance(keeper, photo), d <= thresholds.loose else { continue }
            matches[photo.path] = d <= thresholds.strict ? .close : .review
            kept.append(photo)
        }
        guard kept.count > 1 else { return nil }
        let others = kept.dropFirst().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return SimilarPhotoGroup(id: keeper.path, kind: kind(of: kept), photos: [keeper] + others, matches: matches)
    }

    /// Burst: taken within a couple of minutes at different moments. Edits: the same capture moment (or
    /// no date at all), i.e. one shot saved several times. Otherwise just similar shots.
    static func kind(of photos: [SimilarPhoto]) -> SimilarPhotoGroup.Kind {
        let dates = photos.compactMap(\.captureDate)
        guard dates.count == photos.count, let first = dates.min(), let last = dates.max() else { return .edits }
        if first == last { return .edits }
        return last.timeIntervalSince(first) <= burstWindow * Double(max(1, photos.count - 1)) ? .burst : .similar
    }
}
