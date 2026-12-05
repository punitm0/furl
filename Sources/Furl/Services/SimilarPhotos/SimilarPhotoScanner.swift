import CoreGraphics
import CoreServices
import Foundation
import ImageIO
import Vision

/// Finds near-identical photos (bursts, re-saves, edits of one shot) and old screenshots in ordinary
/// folders. Everything runs on this Mac: ImageIO for sizes and dates, a tiny hash to pick candidate
/// pairs, then Apple's Vision feature prints to compare them. Photos libraries are never opened.
enum SimilarPhotoScanner {
    static func defaultRoots() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["Desktop", "Documents", "Downloads", "Pictures"]
            .map { "\(home)/\($0)" }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "webp", "bmp", "gif", "dng"]
    /// Smaller images are icons and web assets, not photos.
    static let minimumPhotoBytes: Int64 = 64 * 1024
    static let minimumShortSide = 256
    static let screenshotAge: TimeInterval = 30 * 24 * 3600
    /// Pinned so cached prints from older scans always compare with new ones.
    static let featurePrintRevision = VNGenerateImageFeaturePrintRequestRevision2

    private static let skipDirectoryNames: Set<String> = [
        "node_modules", ".git", "Library", ".venv", "venv", "DerivedData", ".Trash", ".next", "target", "build", "dist"
    ]

    /// A folder holding one of these is a code project. Its images are assets other files point to (app
    /// icons at several sizes, site screenshots copied across worktrees), never photos to tidy up.
    static let projectMarkers = [".git", "package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml",
                                 "pubspec.yaml", "Podfile", "Gemfile", "build.gradle", "pom.xml", "CMakeLists.txt"]

    static func isProjectFolder(_ folder: String) -> Bool {
        if (folder as NSString).pathExtension.lowercased() == "xcassets" { return true }
        var info = stat()
        return projectMarkers.contains { lstat((folder as NSString).appendingPathComponent($0), &info) == 0 }
    }

    struct Candidate: Sendable {
        let path: String
        let size: Int64
        let modified: Date?
    }

    // MARK: - Scan

    static func scan(roots: [String], excluded: [String], progress: ScanProgress? = nil,
                     cache: SimilarPhotoCache = .shared, thresholds: SimilarPhotoGrouping.Thresholds = .featurePrintV2,
                     now: Date = Date()) -> SimilarPhotosResult {
        var result = SimilarPhotosResult()
        result.photoLibraries = photoLibraries(in: roots, excluded: excluded)

        progress?.setPhase("Listing images")
        let shotFolder = screenshotFolder()
        var candidates: [Candidate]
        if let index = ScanIndexContext.index, !roots.isEmpty, roots.allSatisfy({ index.covers($0) }) {
            candidates = collect(from: index, roots: roots)
        } else {
            candidates = collect(roots: roots, recursive: true, progress: progress)
        }
        // The screenshot folder may sit outside the scanned folders; its top level is checked too.
        if let shotFolder, !roots.contains(where: { AppState.isInside(shotFolder, $0) }) {
            candidates += collect(roots: [shotFolder], recursive: false, progress: progress)
        }
        candidates = dedupe(candidates).filter { !AppState.isExcluded($0.path, by: excluded) }
        if progress?.isCancelled == true { return result }
        let listed = candidates

        // 1. Cheap facts for every image (cached by size + date).
        progress?.setPhase("Reading images")
        progress?.setSteps(done: 0, total: listed.count)
        let infos = ConcurrentResults<ImageInfo?>(count: listed.count, initial: nil)
        DispatchQueue.concurrentPerform(iterations: listed.count) { i in
            if progress?.isCancelled == true { return }
            autoreleasepool { infos.set(i, info(for: listed[i], cache: cache)) }
            progress?.advanceStep()
            progress?.addItems()
        }
        if progress?.isCancelled == true { cache.save(); return result }
        let read = infos.values
        result.imagesChecked = read.compactMap { $0 }.count

        // 2. Screenshots: kept apart from similar-photo matching.
        var photos: [SimilarPhoto] = []
        var prints: [PhotoFingerprint] = []
        var keys: [Candidate] = []
        for (i, info) in read.enumerated() {
            guard let info else { continue }
            let candidate = candidates[i]
            let isShot = info.isScreenCapture || isDefaultScreenshot(candidate.path, folder: shotFolder)
            if isShot {
                if let modified = candidate.modified, now.timeIntervalSince(modified) > screenshotAge {
                    result.screenshots.append(info.photo(candidate))
                }
                continue
            }
            guard let fp = info.fingerprint, candidate.size >= minimumPhotoBytes,
                  min(fp.pixelWidth, fp.pixelHeight) >= minimumShortSide else { continue }
            photos.append(info.photo(candidate))
            prints.append(fp)
            keys.append(candidate)
        }
        result.screenshots.sort { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }

        // 3. Vision feature prints, only for photos that have a plausible partner.
        progress?.setPhase("Comparing photos")
        let pairs = SimilarPhotoGrouping.candidatePairs(prints)
        let photoKeys = keys
        let involved = Array(Set(pairs.flatMap { [$0.0, $0.1] })).sorted()
        progress?.setSteps(done: 0, total: involved.count)
        let observations = ConcurrentResults<VNFeaturePrintObservation?>(count: photos.count, initial: nil)
        DispatchQueue.concurrentPerform(iterations: involved.count) { n in
            if progress?.isCancelled == true { return }
            let i = involved[n]
            autoreleasepool { observations.set(i, featurePrint(for: photoKeys[i], cache: cache)) }
            progress?.advanceStep()
        }
        cache.save()
        if progress?.isCancelled == true { return result }

        // 4. Group and pick keepers.
        progress?.setPhase("Grouping")
        let obs = observations.values
        let byPath = Dictionary(uniqueKeysWithValues: photos.indices.map { (photos[$0].path, $0) })
        func distance(_ i: Int, _ j: Int) -> Float? {
            guard let a = obs[i], let b = obs[j] else { return nil }
            var d: Float = 0
            return (try? a.computeDistance(&d, to: b)) != nil ? d : nil
        }
        let components = SimilarPhotoGrouping.components(count: photos.count, pairs: pairs, thresholds: thresholds,
                                                         distance: distance)
        result.groups = components.compactMap { members in
            SimilarPhotoGrouping.makeGroup(members.map { photos[$0] }, thresholds: thresholds) { a, b in
                guard let i = byPath[a.path], let j = byPath[b.path] else { return nil }
                return distance(i, j)
            }
        }
        .sorted { $0.reclaimableBytes > $1.reclaimableBytes }
        return result
    }

    // MARK: - Listing

    private static func dedupe(_ candidates: [Candidate]) -> [Candidate] {
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.path).inserted }
    }

    private static func isImage(_ name: String) -> Bool {
        imageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func collect(roots: [String], recursive: Bool, progress: ScanProgress?) -> [Candidate] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey,
                                         .contentModificationDateKey, .fileResourceIdentifierKey]
        var found: [Candidate] = []
        var seenIDs = Set<NSObject>()
        for root in roots where !isProjectFolder(root) {
            var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            if !recursive { options.insert(.skipsSubdirectoryDescendants) }
            guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: Array(keys),
                                                 options: options, errorHandler: { _, _ in progress?.addUnreadable(); return true })
            else { continue }
            for case let url as URL in enumerator {
                if progress?.isCancelled == true { return [] }
                guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    if skipDirectoryNames.contains(url.lastPathComponent) || isProjectFolder(url.path) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true, isImage(url.lastPathComponent), let size = values.fileSize, size > 0
                else { continue }
                let path = url.standardizedFileURL.path
                // iCloud placeholders would be downloaded just to look at them.
                var info = stat()
                if lstat(path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) != 0 { continue }
                if let id = values.fileResourceIdentifier as? NSObject, !seenIDs.insert(id).inserted { continue }
                found.append(Candidate(path: path, size: Int64(size), modified: values.contentModificationDate))
            }
        }
        return found
    }

    /// Same rules as the walk (hidden items, packages and dev folders skipped), read from the shared index.
    /// The index keeps files of 32 KB and up, which covers every photo and nearly every screenshot.
    private static func collect(from index: FileIndex, roots: [String]) -> [Candidate] {
        let inRoots = index.inclusionMask(roots: roots)
        let excluded = index.exclusionMask { id, record in
            record.flags.contains(.hidden) || record.flags.contains(.package) || record.mode != .indexed
                || skipDirectoryNames.contains(index.dirName(id))
                // Only folders inside the roots are worth a look on disk.
                || (inRoots[Int(id)] && isProjectFolder(index.path(ofDir: id)))
        }
        var seenIDs = Set<UInt64>()
        var found: [Candidate] = []
        for file in index.files where inRoots[Int(file.dir)] && !excluded[Int(file.dir)] {
            let name = index.name(file.name)
            guard isImage(name), !name.hasPrefix("."), file.bsdFlags & UInt32(UF_HIDDEN) == 0,
                  file.bsdFlags & UInt32(SF_DATALESS) == 0 else { continue }
            if file.linkCount > 1 && !seenIDs.insert(file.fileID).inserted { continue }
            found.append(Candidate(path: index.path(of: file), size: file.logicalSize, modified: file.modifiedDate))
        }
        return found
    }

    /// `*.photoslibrary` packages at the top two levels of each root. Only their names are read.
    static func photoLibraries(in roots: [String], excluded: [String]) -> [String] {
        let fm = FileManager.default
        var found: [String] = []
        func look(_ folder: String, depth: Int) {
            guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return }
            for name in names where !name.hasPrefix(".") {
                let path = (folder as NSString).appendingPathComponent(name)
                if name.lowercased().hasSuffix(".photoslibrary") {
                    found.append(path)
                } else if depth > 0, !skipDirectoryNames.contains(name) {
                    var isDir: ObjCBool = false
                    var info = stat()
                    if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
                       fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                        look(path, depth: depth - 1)
                    }
                }
            }
        }
        for root in roots { look(root, depth: 1) }
        return Array(Set(found)).filter { !AppState.isExcluded($0, by: excluded) }.sorted()
    }

    // MARK: - Screenshots

    /// Where macOS saves screenshots (`defaults read com.apple.screencapture location`), else the Desktop.
    static func screenshotFolder() -> String? {
        let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        let path = (custom.map { ($0 as NSString).expandingTildeInPath }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static let screenshotName = try! NSRegularExpression(
        pattern: #"^(Screenshot|Screen Shot) \d{4}-\d{2}-\d{2} at .+\.(png|jpe?g|heic|tiff?|pdf)$"#, options: [.caseInsensitive])

    /// The default "Screenshot 2026-08-04 at 10.12.33.png" name, directly inside the screenshot folder.
    static func isDefaultScreenshot(_ path: String, folder: String?) -> Bool {
        guard let folder, (path as NSString).deletingLastPathComponent == folder else { return false }
        let name = (path as NSString).lastPathComponent
        return screenshotName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// Spotlight's own "made with the screenshot tool" flag. Local metadata only.
    static func spotlightSaysScreenshot(_ path: String) -> Bool {
        guard let item = MDItemCreate(nil, path as CFString),
              let value = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) else { return false }
        return (value as? Bool) ?? ((value as? NSNumber)?.boolValue ?? false)
    }

    // MARK: - Reading one image

    struct ImageInfo: Sendable {
        var fingerprint: PhotoFingerprint?
        var isScreenCapture: Bool

        func photo(_ candidate: Candidate) -> SimilarPhoto {
            SimilarPhoto(path: candidate.path, sizeBytes: candidate.size, modified: candidate.modified,
                         captureDate: fingerprint?.captureDate, pixelWidth: fingerprint?.pixelWidth ?? 0,
                         pixelHeight: fingerprint?.pixelHeight ?? 0, sharpness: fingerprint?.sharpness ?? 0)
        }
    }

    static func info(for candidate: Candidate, cache: SimilarPhotoCache) -> ImageInfo {
        if let entry = cache.entry(for: candidate.path, size: candidate.size, modified: candidate.modified) {
            return ImageInfo(fingerprint: entry.fingerprint, isScreenCapture: entry.isScreenCapture)
        }
        let fp = fingerprint(atPath: candidate.path)
        let shot = spotlightSaysScreenshot(candidate.path)
        cache.store(candidate.path, size: candidate.size, modified: candidate.modified, fingerprint: fp, isScreenCapture: shot)
        return ImageInfo(fingerprint: fp, isScreenCapture: shot)
    }

    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    static func fingerprint(atPath path: String) -> PhotoFingerprint? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        var width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        var height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }
        guard width > 0, height > 0 else { return nil }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let dateText = exif?[kCGImagePropertyExifDateTimeOriginal] as? String ?? tiff?[kCGImagePropertyTIFFDateTime] as? String
        let captureDate = dateText.flatMap { exifDate.date(from: $0) }
        guard let thumb = thumbnail(source, maxPixel: 256) else { return nil }
        return PhotoFingerprint(pixelWidth: width, pixelHeight: height, captureDate: captureDate,
                                dHash: differenceHash(thumb), sharpness: laplacianVariance(thumb))
    }

    static func thumbnail(_ source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: false
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Greyscale pixels of `image` drawn at `width`×`height`.
    static func greyPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// dHash: 8 rows of 8 "is this pixel brighter than its right neighbour" bits on a 9×8 copy.
    static func differenceHash(_ image: CGImage) -> UInt64 {
        guard let px = greyPixels(image, width: 9, height: 8) else { return 0 }
        var hash: UInt64 = 0
        for row in 0..<8 {
            for col in 0..<8 {
                hash <<= 1
                if px[row * 9 + col] > px[row * 9 + col + 1] { hash |= 1 }
            }
        }
        return hash
    }

    /// Variance of the 4-neighbour Laplacian on the (≤256 px) thumbnail: a standard focus measure.
    static func laplacianVariance(_ image: CGImage) -> Double {
        let w = image.width, h = image.height
        guard w >= 3, h >= 3, let px = greyPixels(image, width: w, height: h) else { return 0 }
        var sum = 0.0, sumSq = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let c = y * w + x
                let v = Double(Int(px[c - 1]) + Int(px[c + 1]) + Int(px[c - w]) + Int(px[c + w]) - 4 * Int(px[c]))
                sum += v
                sumSq += v * v
            }
        }
        let n = Double((w - 2) * (h - 2))
        let mean = sum / n
        return sumSq / n - mean * mean
    }

    // MARK: - Vision

    static func featurePrint(for candidate: Candidate, cache: SimilarPhotoCache) -> VNFeaturePrintObservation? {
        let revision = featurePrintRevision
        if let data = cache.featurePrint(for: candidate.path, size: candidate.size, modified: candidate.modified, revision: revision),
           let saved = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data) {
            return saved
        }
        guard let observation = computeFeaturePrint(atPath: candidate.path) else { return nil }
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: observation, requiringSecureCoding: true) {
            cache.storeFeaturePrint(data, revision: revision, for: candidate.path, size: candidate.size, modified: candidate.modified)
        }
        return observation
    }

    static func computeFeaturePrint(atPath path: String) -> VNFeaturePrintObservation? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = thumbnail(source, maxPixel: 512) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = featurePrintRevision
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        return request.results?.first
    }
}
