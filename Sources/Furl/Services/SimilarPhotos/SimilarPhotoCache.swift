import Foundation

/// Remembers what Similar photos learned about each image (size, dates, hash, sharpness, the Vision
/// feature print) so a rescan only reads new or changed images. An entry is used only while the file's
/// size and modification date are exactly what they were; anything else reads the file again.
///
/// Stored as a binary property list in Furl's caches folder (owner-only, see PrivateStorage). Local only
/// and safe to delete.
final class SimilarPhotoCache: @unchecked Sendable {
    struct Entry: Codable, Sendable {
        var size: Int64
        var modified: Double
        var fingerprint: PhotoFingerprint?
        var isScreenCapture: Bool
        /// NSKeyedArchiver data of a VNFeaturePrintObservation, made with `printRevision`.
        var featurePrint: Data?
        var printRevision: Int?
        var lastSeen: Double
    }

    static let shared = SimilarPhotoCache(url: AppIdentity.cachesDirectory.appendingPathComponent("similar-photos.plist"))

    /// Entries not seen by any scan for this long are dropped on save.
    static let forgetAfter: TimeInterval = 90 * 24 * 3600

    private let url: URL
    private let lock = NSLock()
    private var entries: [String: Entry]?
    private var dirty = false

    init(url: URL) {
        self.url = url
    }

    /// Whole seconds since 1970: the shared index keeps whole seconds while a walk reads fractions, so
    /// both must give the same key.
    static func stamp(_ date: Date?) -> Double {
        date.map { floor($0.timeIntervalSince1970) } ?? 0
    }

    private func loaded() -> [String: Entry] {
        if let entries { return entries }
        var decoded: [String: Entry] = [:]
        if let data = try? Data(contentsOf: url) {
            decoded = (try? PropertyListDecoder().decode([String: Entry].self, from: data)) ?? [:]
        }
        entries = decoded
        return decoded
    }

    /// The entry for `path` if it was made for this exact size and modification date.
    func entry(for path: String, size: Int64, modified: Date?) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        guard var entry = loaded()[path], entry.size == size,
              entry.modified == Self.stamp(modified) else { return nil }
        // Refreshing "last seen" is only worth a rewrite of the file once a day.
        let now = Date().timeIntervalSinceReferenceDate
        if now - entry.lastSeen > 24 * 3600 {
            entry.lastSeen = now
            entries?[path] = entry
            dirty = true
        }
        return entry
    }

    func store(_ path: String, size: Int64, modified: Date?, fingerprint: PhotoFingerprint?, isScreenCapture: Bool) {
        lock.lock(); defer { lock.unlock() }
        // Mutate `entries` in place: a local copy would duplicate the whole dictionary on every image.
        let old = loaded()[path]
        let stamp = Self.stamp(modified)
        // Keep a feature print already made for this exact version of the file.
        let kept = old.flatMap { $0.size == size && $0.modified == stamp ? $0 : nil }
        entries?[path] = Entry(size: size, modified: stamp, fingerprint: fingerprint, isScreenCapture: isScreenCapture,
                               featurePrint: kept?.featurePrint, printRevision: kept?.printRevision,
                               lastSeen: Date().timeIntervalSinceReferenceDate)
        dirty = true
    }

    /// The saved feature print, if it matches this version of the file and `revision`.
    func featurePrint(for path: String, size: Int64, modified: Date?, revision: Int) -> Data? {
        guard let entry = entry(for: path, size: size, modified: modified), entry.printRevision == revision else { return nil }
        return entry.featurePrint
    }

    func storeFeaturePrint(_ data: Data, revision: Int, for path: String, size: Int64, modified: Date?) {
        lock.lock(); defer { lock.unlock() }
        guard var entry = loaded()[path], entry.size == size,
              entry.modified == Self.stamp(modified) else { return }
        entry.featurePrint = data
        entry.printRevision = revision
        entries?[path] = entry
        dirty = true
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return loaded().count
    }

    /// Writes changes (if any), dropping entries no scan has seen for `forgetAfter`.
    func save(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard dirty, var all = entries else { return }
        let cutoff = now.timeIntervalSinceReferenceDate - Self.forgetAfter
        all = all.filter { $0.value.lastSeen >= cutoff }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(all) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if (try? data.write(to: url, options: .atomic)) != nil {
            entries = all
            dirty = false
        }
    }
}
