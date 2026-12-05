import CoreGraphics
import ImageIO
import XCTest
@testable import Furl

final class SimilarPhotosTests: XCTestCase {
    private let t = SimilarPhotoGrouping.Thresholds(strict: 0.2, loose: 0.45)

    private func photo(_ name: String, w: Int = 4000, h: Int = 3000, sharp: Double = 100,
                       taken: Date? = nil, modified: Date? = nil, size: Int64 = 3_000_000) -> SimilarPhoto {
        SimilarPhoto(path: "/p/\(name)", sizeBytes: size, modified: modified, captureDate: taken,
                     pixelWidth: w, pixelHeight: h, sharpness: sharp)
    }

    /// Symmetric distance table keyed by names.
    private func table(_ pairs: [String: Float]) -> (SimilarPhoto, SimilarPhoto) -> Float? {
        { a, b in pairs["\(a.name)|\(b.name)"] ?? pairs["\(b.name)|\(a.name)"] }
    }

    // MARK: Keeper

    func testKeeperPrefersResolutionThenSharpnessThenNewest() {
        let old = Date(timeIntervalSince1970: 1_000), new = Date(timeIntervalSince1970: 2_000)
        let small = photo("small", w: 2000, h: 1500, sharp: 900, taken: new)
        let big = photo("big", sharp: 10, taken: old)
        XCTAssertEqual(SimilarPhotoGrouping.keeper(of: [small, big])?.name, "big", "more pixels wins over sharpness")

        let blurry = photo("blurry", sharp: 50, taken: new)
        let crisp = photo("crisp", sharp: 80, taken: old)
        XCTAssertEqual(SimilarPhotoGrouping.keeper(of: [blurry, crisp])?.name, "crisp", "same size: sharper wins")

        let older = photo("older", taken: old)
        let newer = photo("newer", taken: new)
        XCTAssertEqual(SimilarPhotoGrouping.keeper(of: [older, newer])?.name, "newer", "tie: newest wins")
    }

    // MARK: Grouping with injected distances

    func testStrictMatchesAreCloseLooseOnesAreReviewFarOnesDropped() throws {
        let k = photo("k", w: 6000, h: 4000)
        let resave = photo("resave", w: 6000, h: 4000)
        let edit = photo("edit", w: 6000, h: 4000)
        let chained = photo("chained", w: 6000, h: 4000)
        let distance = table(["k|resave": 0.1, "k|edit": 0.3, "k|chained": 0.8, "edit|chained": 0.2])
        let group = try XCTUnwrap(SimilarPhotoGrouping.makeGroup([resave, edit, chained, k], thresholds: t, distance: distance))
        XCTAssertEqual(group.keeper?.name, "k")
        XCTAssertEqual(group.photos.first?.name, "k", "keeper is listed first")
        XCTAssertEqual(group.match(resave), .close)
        XCTAssertEqual(group.match(edit), .review)
        XCTAssertFalse(group.photos.contains(chained), "only joined through a chain and far from the keeper")
        XCTAssertEqual(group.closePaths, [resave.path], "the keeper is never in the ticked set")
    }

    func testThresholdBoundaries() throws {
        let k = photo("k", w: 5000)
        let atStrict = photo("a")
        let atLoose = photo("b")
        let over = photo("c")
        let distance = table(["k|a": 0.2, "k|b": 0.45, "k|c": 0.4501])
        let group = try XCTUnwrap(SimilarPhotoGrouping.makeGroup([k, atStrict, atLoose, over], thresholds: t, distance: distance))
        XCTAssertEqual(group.match(atStrict), .close)
        XCTAssertEqual(group.match(atLoose), .review)
        XCTAssertFalse(group.photos.contains(over))
    }

    func testGroupOfOnlyKeeperIsDropped() {
        let distance = table(["a|b": 0.9])
        XCTAssertNil(SimilarPhotoGrouping.makeGroup([photo("a", w: 5000), photo("b")], thresholds: t, distance: distance))
    }

    func testComponentsJoinOnlyWithinLooseThreshold() {
        // 0–1 close, 1–2 close (chain), 3–4 too far, 5 alone, one pair Vision couldn't compare.
        let d: [Int: [Int: Float]] = [0: [1: 0.1], 1: [2: 0.4], 3: [4: 0.6], 4: [5: 0.0]]
        let pairs = [(0, 1), (1, 2), (3, 4), (4, 5)]
        let groups = SimilarPhotoGrouping.components(count: 6, pairs: pairs, thresholds: t) { i, j in
            i == 4 && j == 5 ? nil : d[i]?[j]
        }
        XCTAssertEqual(groups, [[0, 1, 2]])
    }

    // MARK: Pre-filter

    func testCandidatePairsNeedMatchingShapeAndTimeOrHash() {
        let t0 = Date(timeIntervalSince1970: 10_000)
        let prints = [
            PhotoFingerprint(pixelWidth: 4000, pixelHeight: 3000, captureDate: t0, dHash: 0, sharpness: 1),
            // Burst frame 30 s later, very different hash: paired by time.
            PhotoFingerprint(pixelWidth: 4000, pixelHeight: 3000, captureDate: t0 + 30, dHash: .max, sharpness: 1),
            // Portrait re-save, no date, near-identical hash: paired by hash (shape ignores orientation).
            PhotoFingerprint(pixelWidth: 1500, pixelHeight: 2000, captureDate: nil, dHash: 0b111, sharpness: 1),
            // Panorama: different shape, never paired.
            PhotoFingerprint(pixelWidth: 8000, pixelHeight: 2000, captureDate: t0, dHash: 0, sharpness: 1),
            // Same shape, an hour later, different hash: not paired.
            PhotoFingerprint(pixelWidth: 4000, pixelHeight: 3000, captureDate: t0 + 3600, dHash: 0xFFFF_FFFF, sharpness: 1),
        ]
        let pairs = Set(SimilarPhotoGrouping.candidatePairs(prints).map { "\($0.0)-\($0.1)" })
        XCTAssertTrue(pairs.contains("0-1"))
        XCTAssertTrue(pairs.contains("0-2"))
        XCTAssertFalse(pairs.contains { $0.contains("3") })
        XCTAssertFalse(pairs.contains("0-4"))
        XCTAssertFalse(pairs.contains("1-4"), "hash of 1 is all ones, 4 has 32 ones: too far, and an hour apart")
    }

    func testKindOfGroup() {
        let t0 = Date(timeIntervalSince1970: 50_000)
        XCTAssertEqual(SimilarPhotoGrouping.kind(of: [photo("a", taken: t0), photo("b", taken: t0 + 2)]), .burst)
        XCTAssertEqual(SimilarPhotoGrouping.kind(of: [photo("a", taken: t0), photo("b", taken: t0)]), .edits)
        XCTAssertEqual(SimilarPhotoGrouping.kind(of: [photo("a"), photo("b", taken: t0)]), .edits)
        XCTAssertEqual(SimilarPhotoGrouping.kind(of: [photo("a", taken: t0), photo("b", taken: t0 + 86_400)]), .similar)
    }

    // MARK: Removal plan

    func testPlanNeverRemovesKeeperAndSkipsGroupsWhoseKeeperChanged() throws {
        let k1 = photo("k1", w: 5000), a = photo("a"), r = photo("r")
        let g1 = try XCTUnwrap(SimilarPhotoGrouping.makeGroup([k1, a, r], thresholds: t, distance: table(["k1|a": 0.1, "k1|r": 0.3])))
        let k2 = photo("k2", w: 5000), b = photo("b")
        let g2 = try XCTUnwrap(SimilarPhotoGrouping.makeGroup([k2, b], thresholds: t, distance: table(["k2|b": 0.05])))
        let shot = photo("Screenshot.png")
        // Even if a keeper's path ends up in the selection, it is never removed.
        let selection: Set<String> = [k1.path, a.path, r.path, b.path, shot.path]
        let plan = SimilarPhotosStore.plan(groups: [g1, g2], screenshots: [shot], selection: selection) { $0.path != k2.path }
        XCTAssertEqual(Set(plan.paths), [a.path, r.path, shot.path])
        XCTAssertEqual(plan.keptInstead, 1, "b stays: its keeper changed since the scan")
    }

    // MARK: Screenshots

    func testDefaultScreenshotNameOnlyCountsInScreenshotFolder() {
        let folder = "/Users/me/Desktop"
        XCTAssertTrue(SimilarPhotoScanner.isDefaultScreenshot("\(folder)/Screenshot 2026-08-04 at 10.12.33.png", folder: folder))
        XCTAssertTrue(SimilarPhotoScanner.isDefaultScreenshot("\(folder)/Screen Shot 2019-01-02 at 9.00.00 AM.png", folder: folder))
        XCTAssertFalse(SimilarPhotoScanner.isDefaultScreenshot("\(folder)/sub/Screenshot 2026-08-04 at 10.12.33.png", folder: folder))
        XCTAssertFalse(SimilarPhotoScanner.isDefaultScreenshot("\(folder)/Holiday.png", folder: folder))
        XCTAssertFalse(SimilarPhotoScanner.isDefaultScreenshot("\(folder)/Screenshot 2026-08-04 at 10.12.33.png", folder: nil))
    }

    func testCodeProjectsAreSkipped() throws {
        let dir = try TempDir()
        let fm = FileManager.default
        for folder in ["photos", "site/.git", "app/Assets.xcassets", "tool", "worktree"] {
            try fm.createDirectory(atPath: dir.file(folder), withIntermediateDirectories: true)
        }
        try dir.write("photos/a.jpg", "x")
        try dir.write("site/hero.png", "x")
        try dir.write("app/Assets.xcassets/icon.png", "x")
        try dir.write("tool/package.json", "{}")
        try dir.write("tool/logo.png", "x")
        try dir.write("worktree/.git", "gitdir: /elsewhere")   // a linked worktree has a .git file
        try dir.write("worktree/shot.png", "x")
        let found = SimilarPhotoScanner.collect(roots: [dir.path], recursive: true, progress: nil).map(\.path)
        XCTAssertEqual(found.map { ($0 as NSString).lastPathComponent }, ["a.jpg"])
    }

    // MARK: Cache

    func testCacheInvalidatesOnSizeOrDateChange() throws {
        let dir = try TempDir()
        let url = URL(fileURLWithPath: dir.file("cache.plist"))
        let cache = SimilarPhotoCache(url: url)
        let date = Date(timeIntervalSince1970: 1_700_000_000.75)
        let fp = PhotoFingerprint(pixelWidth: 10, pixelHeight: 20, captureDate: nil, dHash: 42, sharpness: 3)
        cache.store("/x.jpg", size: 100, modified: date, fingerprint: fp, isScreenCapture: true)
        cache.storeFeaturePrint(Data([1, 2, 3]), revision: 2, for: "/x.jpg", size: 100, modified: date)

        XCTAssertEqual(cache.entry(for: "/x.jpg", size: 100, modified: date)?.fingerprint, fp)
        // The shared index keeps whole seconds; a walk reads fractions. Both must hit.
        XCTAssertNotNil(cache.entry(for: "/x.jpg", size: 100, modified: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertNil(cache.entry(for: "/x.jpg", size: 101, modified: date), "size changed")
        XCTAssertNil(cache.entry(for: "/x.jpg", size: 100, modified: date + 1), "modified changed")
        XCTAssertNil(cache.featurePrint(for: "/x.jpg", size: 100, modified: date, revision: 1), "other Vision revision")
        XCTAssertEqual(cache.featurePrint(for: "/x.jpg", size: 100, modified: date, revision: 2), Data([1, 2, 3]))

        // A changed file is read again; its old feature print must not survive.
        cache.store("/x.jpg", size: 200, modified: date + 5, fingerprint: fp, isScreenCapture: false)
        XCTAssertNil(cache.featurePrint(for: "/x.jpg", size: 200, modified: date + 5, revision: 2))
        // Re-storing the same version keeps the print.
        cache.storeFeaturePrint(Data([9]), revision: 2, for: "/x.jpg", size: 200, modified: date + 5)
        cache.store("/x.jpg", size: 200, modified: date + 5, fingerprint: fp, isScreenCapture: false)
        XCTAssertEqual(cache.featurePrint(for: "/x.jpg", size: 200, modified: date + 5, revision: 2), Data([9]))
        // A print for a version that isn't the cached one is ignored.
        cache.storeFeaturePrint(Data([7]), revision: 2, for: "/x.jpg", size: 1, modified: date)
        XCTAssertNil(cache.featurePrint(for: "/x.jpg", size: 1, modified: date, revision: 2))

        cache.save()
        let reloaded = SimilarPhotoCache(url: url)
        XCTAssertEqual(reloaded.entry(for: "/x.jpg", size: 200, modified: date + 5)?.isScreenCapture, false)
        XCTAssertEqual(reloaded.featurePrint(for: "/x.jpg", size: 200, modified: date + 5, revision: 2), Data([9]))
    }

    func testCacheForgetsEntriesNotSeenForLong() throws {
        let dir = try TempDir()
        let url = URL(fileURLWithPath: dir.file("cache.plist"))
        let cache = SimilarPhotoCache(url: url)
        cache.store("/old.jpg", size: 1, modified: nil, fingerprint: nil, isScreenCapture: false)
        cache.save(now: Date().addingTimeInterval(SimilarPhotoCache.forgetAfter + 60))
        XCTAssertEqual(SimilarPhotoCache(url: url).count, 0)
    }

    // MARK: Real images (ImageIO + hash + sharpness, no Vision model download)

    func testFingerprintReadsSizeHashAndSharpness() throws {
        let dir = try TempDir()
        let sharpPath = dir.file("sharp.png"), flatPath = dir.file("flat.png")
        try writePNG(sharpPath, width: 300, height: 200) { x, y in (x / 10 + y / 10) % 2 == 0 ? 255 : 0 }
        try writePNG(flatPath, width: 300, height: 200) { _, _ in 128 }
        let sharp = try XCTUnwrap(SimilarPhotoScanner.fingerprint(atPath: sharpPath))
        let flat = try XCTUnwrap(SimilarPhotoScanner.fingerprint(atPath: flatPath))
        XCTAssertEqual(sharp.pixelWidth, 300)
        XCTAssertEqual(sharp.pixelHeight, 200)
        XCTAssertGreaterThan(sharp.sharpness, flat.sharpness)
        XCTAssertEqual(flat.dHash, 0, "a flat image has no brighter-than-neighbour bits")
    }

    private func writePNG(_ path: String, width: Int, height: Int, value: (Int, Int) -> UInt8) throws {
        var bytes = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height { for x in 0..<width { bytes[y * width + x] = value(x, y) } }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}

/// Manual timing on a real folder: `FURL_SIMILAR_BENCH=~/Pictures swift test -c release -Xswiftc -enable-testing
/// --filter SimilarPhotosBench`. Skipped otherwise. Uses a throwaway cache: first run cold, second warm.
final class SimilarPhotosBench: XCTestCase {
    func testScanRealFolder() throws {
        guard let root = ProcessInfo.processInfo.environment["FURL_SIMILAR_BENCH"] else { throw XCTSkip("set FURL_SIMILAR_BENCH") }
        let dir = try TempDir()
        let cache = SimilarPhotoCache(url: URL(fileURLWithPath: dir.file("bench.plist")))
        for label in ["cold", "warm"] {
            let start = Date()
            let result = SimilarPhotoScanner.scan(roots: [(root as NSString).expandingTildeInPath], excluded: [], cache: cache)
            let seconds = Date().timeIntervalSince(start)
            print("SIMILAR-BENCH \(label): \(result.imagesChecked) images, \(result.groups.count) groups "
                  + "(\(result.groups.reduce(0) { $0 + $1.photos.count }) photos), \(result.screenshots.count) old screenshots, "
                  + "\(result.photoLibraries.count) Photos libraries, \(String(format: "%.1f", seconds)) s")
            if label == "warm", ProcessInfo.processInfo.environment["FURL_SIMILAR_LIST"] != nil {
                for g in result.groups.prefix(40) {
                    print("SIMILAR-GROUP \(g.kind) " + g.photos.map { "\(g.match($0)) \($0.path)" }.joined(separator: " | "))
                }
            }
        }
    }
}
