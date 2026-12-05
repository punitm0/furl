import Foundation

// Cloud Cleanup: files already stored in iCloud Drive or another File Provider cloud that are downloaded
// and fully uploaded. Making them online-only (evicting the local copy) frees space and deletes nothing:
// the file stays in the cloud and downloads again when opened.

/// What the system says about one item in a cloud folder. Read through `CloudResourceValueProvider`
/// so the selection rules can be tested without a real cloud.
struct CloudItemValues: Equatable, Sendable {
    enum Download: Equatable, Sendable {
        /// The local copy is the latest version.
        case current
        /// A local copy exists but a newer version is in the cloud.
        case downloaded
        /// Online-only already.
        case notDownloaded
        case unknown
    }

    var isUbiquitous = false
    var download: Download = .unknown
    /// nil when the provider doesn't report it.
    var isUploaded: Bool?
    var isUploading = false
    var hasUnresolvedConflicts = false
    var isExcludedFromSync = false
    var isShared = false
    var isDirectory = false
    var isPackage = false
    var isSymlink = false
    var isHidden = false
    var allocatedBytes: Int64 = 0
    var accessDate: Date?
    var modificationDate: Date?

    /// The later of last access and last change: the conservative "last opened".
    var lastOpened: Date? {
        switch (accessDate, modificationDate) {
        case let (a?, m?): return max(a, m)
        case let (a?, nil): return a
        case let (nil, m?): return m
        default: return nil
        }
    }
}

protocol CloudResourceValueProvider: Sendable {
    /// Fresh values (never cached), or nil when the item can't be read.
    func values(for url: URL) -> CloudItemValues?
}

/// The real provider: URL resource values.
struct SystemCloudResourceValues: CloudResourceValueProvider {
    static let keys: Set<URLResourceKey> = [
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsUploadedKey,
        .ubiquitousItemIsUploadingKey, .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemIsExcludedFromSyncKey,
        .ubiquitousItemIsSharedKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentAccessDateKey, .contentModificationDateKey,
    ]

    func values(for url: URL) -> CloudItemValues? {
        var url = url
        url.removeAllCachedResourceValues()
        guard let v = try? url.resourceValues(forKeys: Self.keys) else { return nil }
        var out = CloudItemValues()
        out.isUbiquitous = v.isUbiquitousItem ?? false
        switch v.ubiquitousItemDownloadingStatus {
        case .some(.current): out.download = .current
        case .some(.downloaded): out.download = .downloaded
        case .some(.notDownloaded): out.download = .notDownloaded
        default: out.download = .unknown
        }
        out.isUploaded = v.ubiquitousItemIsUploaded
        out.isUploading = v.ubiquitousItemIsUploading ?? false
        out.hasUnresolvedConflicts = v.ubiquitousItemHasUnresolvedConflicts ?? false
        out.isExcludedFromSync = v.ubiquitousItemIsExcludedFromSync ?? false
        out.isShared = v.ubiquitousItemIsShared ?? false
        out.isDirectory = v.isDirectory ?? false
        out.isPackage = v.isPackage ?? false
        out.isSymlink = v.isSymbolicLink ?? false
        out.isHidden = v.isHidden ?? false
        out.allocatedBytes = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        out.accessDate = v.contentAccessDate
        out.modificationDate = v.contentModificationDate
        return out
    }
}

// MARK: - Rules

enum CloudRules {
    /// Default selection: files not opened for this many days.
    static let staleDays = 30

    enum Verdict: Equatable {
        case eligible
        /// Online-only already: nothing to free.
        case alreadyOnlineOnly
        /// Not confirmed safe in the cloud (not uploaded, uploading, conflicts, excluded, older local copy…).
        case notConfirmed
        /// Not a cloud file at all (local-only items, folders, links).
        case notCloud
    }

    /// Whether one item can be made online-only. Anything not confirmed as uploaded is left alone.
    static func verdict(_ v: CloudItemValues) -> Verdict {
        guard !v.isSymlink, !v.isHidden else { return .notCloud }
        guard !v.isDirectory || v.isPackage else { return .notCloud }
        guard v.isUbiquitous else { return .notCloud }
        if v.download == .notDownloaded { return .alreadyOnlineOnly }
        guard v.download == .current,
              v.isUploaded == true,
              !v.isUploading,
              !v.hasUnresolvedConflicts,
              !v.isExcludedFromSync else { return .notConfirmed }
        return .eligible
    }

    /// Not opened in `staleDays` days. Unknown dates count as recent, so they're never picked for you.
    static func isStale(_ lastOpened: Date?, now: Date, days: Int = staleDays) -> Bool {
        guard let lastOpened else { return false }
        return now.timeIntervalSince(lastOpened) >= TimeInterval(days) * 86_400
    }

    /// Ticked when the list first shows: stale and not shared (others may be working in a shared file).
    static func isDefaultSelected(_ file: CloudFile, now: Date, days: Int = staleDays) -> Bool {
        !file.isShared && isStale(file.lastOpened, now: now, days: days)
    }

    /// Re-checks a file right before it's evicted: still eligible, and the same size and date as scanned.
    static func stillSafe(_ file: CloudFile, now values: CloudItemValues?) -> Bool {
        guard let values, verdict(values) == .eligible else { return false }
        if !file.isPackage {
            guard values.allocatedBytes == file.sizeBytes else { return false }
        }
        return values.modificationDate == file.modificationDate
    }
}

// MARK: - Models

struct CloudFile: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let name: String
    let sizeBytes: Int64
    let lastOpened: Date?
    let modificationDate: Date?
    let isShared: Bool
    let isPackage: Bool
}

/// A top folder inside a cloud (or a loose file at its top level).
struct CloudGroup: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let path: String
    /// Largest first.
    var files: [CloudFile]
    var sizeBytes: Int64 { files.reduce(0) { $0 + $1.sizeBytes } }
    var isShared: Bool { files.contains(where: \.isShared) }
}

struct CloudProvider: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case iCloud, fileProvider }

    var id: String { rootPaths.first ?? name }
    let name: String
    let kind: Kind
    let rootPaths: [String]
    /// Largest first.
    var groups: [CloudGroup]
    /// Everything stored on this Mac in this cloud, eligible or not.
    var localBytes: Int64
    /// False when the provider doesn't report upload status: shown for information only.
    var isSupported: Bool
    var fileCount: Int { groups.reduce(0) { $0 + $1.files.count } }
}

struct CloudScanResult: Sendable {
    var providers: [CloudProvider]
    var finishedAt: Date
    var supported: [CloudProvider] { providers.filter(\.isSupported) }
    var unsupported: [CloudProvider] { providers.filter { !$0.isSupported && $0.localBytes > 0 } }
    var allFiles: [CloudFile] { supported.flatMap { $0.groups.flatMap(\.files) } }
}

// MARK: - Scanner

/// One cloud root to walk.
struct CloudRoot: Sendable {
    let providerName: String
    let kind: CloudProvider.Kind
    /// Folders whose children become the top-level groups.
    let path: String
    /// Name for files that sit directly in `path` (nil: each such file is its own group).
    var groupLabel: String?
}

enum CloudScanner {
    /// Apple's document apps whose iCloud folders Finder shows inside iCloud Drive. Other apps' containers
    /// often hold backups or app data (wallets, messengers), so they're never offered.
    static let documentAppContainers: [String: String] = [
        "com~apple~Pages": "Pages", "com~apple~Numbers": "Numbers", "com~apple~Keynote": "Keynote",
        "com~apple~Preview": "Preview", "com~apple~TextEdit": "TextEdit", "com~apple~QuickTimePlayerX": "QuickTime Player",
        "com~apple~ScriptEditor2": "Script Editor", "com~apple~Automator": "Automator",
    ]

    /// iCloud Drive plus the Documents folders of Apple's document apps in it, and every File Provider
    /// cloud in ~/Library/CloudStorage. Other app containers are never touched.
    static func discoverRoots(home: String = NSHomeDirectory()) -> [CloudRoot] {
        let fm = FileManager.default
        var roots: [CloudRoot] = []
        let mobile = (home as NSString).appendingPathComponent("Library/Mobile Documents")
        let drive = (mobile as NSString).appendingPathComponent("com~apple~CloudDocs")
        if fm.fileExists(atPath: drive) {
            roots.append(CloudRoot(providerName: "iCloud Drive", kind: .iCloud, path: drive))
        }
        for (container, app) in documentAppContainers.sorted(by: { $0.value < $1.value }) {
            let docs = ((mobile as NSString).appendingPathComponent(container) as NSString).appendingPathComponent("Documents")
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: docs, isDirectory: &isDir), isDir.boolValue, !isSymlink(docs) else { continue }
            roots.append(CloudRoot(providerName: "iCloud Drive", kind: .iCloud, path: docs, groupLabel: app))
        }
        let storage = (home as NSString).appendingPathComponent("Library/CloudStorage")
        if let clouds = try? fm.contentsOfDirectory(atPath: storage) {
            for folder in clouds.sorted() where !folder.hasPrefix(".") {
                let path = (storage as NSString).appendingPathComponent(folder)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, !isSymlink(path) else { continue }
                roots.append(CloudRoot(providerName: providerName(forCloudStorageFolder: folder), kind: .fileProvider, path: path))
            }
        }
        return roots
    }

    /// "GoogleDrive-name@example.com" → "Google Drive"; "OneDrive-Personal" → "OneDrive"; "Dropbox" → "Dropbox".
    static func providerName(forCloudStorageFolder folder: String) -> String {
        let base = folder.split(separator: "-", maxSplits: 1).first.map(String.init) ?? folder
        switch base.lowercased() {
        case "googledrive": return "Google Drive"
        case "onedrive": return "OneDrive"
        case "dropbox": return "Dropbox"
        case "box": return "Box"
        case "pcloud", "pclouddrive": return "pCloud"
        default: return base
        }
    }

    /// Eviction deletes nothing, so `DeletionService.isProtected` (which guards these very folders against
    /// deletion) doesn't apply. Instead a file is only ever evicted from inside the two cloud folders.
    static func isInCloudFolder(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        let real = realPath(path)
        return ["Library/Mobile Documents", "Library/CloudStorage"].contains { sub in
            real.hasPrefix(realPath((home as NSString).appendingPathComponent(sub)) + "/")
        }
    }

    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func isSymlink(_ path: String) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }

    /// Walks the roots and keeps only eligible files. `progress` gets (files checked, eligible bytes, folder).
    static func scan(
        roots: [CloudRoot],
        provider values: CloudResourceValueProvider = SystemCloudResourceValues(),
        isCancelled: @Sendable () -> Bool = { false },
        progress: (@Sendable (Int, Int64, String) -> Void)? = nil
    ) -> CloudScanResult {
        var byProvider: [String: CloudProvider] = [:]
        var order: [String] = []
        var checked = 0
        var eligibleBytes: Int64 = 0

        for root in roots {
            if isCancelled() { break }
            var groups: [String: CloudGroup] = [:]
            var localBytes: Int64 = 0
            var sawCloudStatus = false
            let rootURL = URL(fileURLWithPath: root.path)
            // The walker reports real paths (/private/var, not /var), so compare against the real root.
            let rootPath = realPath(root.path)
            guard let walker = FileManager.default.enumerator(
                at: rootURL, includingPropertiesForKeys: Array(SystemCloudResourceValues.keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in walker {
                if isCancelled() { break }
                guard let v = values.values(for: url) else { continue }
                if v.isUbiquitous && v.isUploaded != nil { sawCloudStatus = true }
                if v.isDirectory && !v.isPackage { continue }
                checked += 1
                var size = v.allocatedBytes
                if v.isPackage, v.download != .notDownloaded {
                    size = FileSizeHelper.directorySize(at: url)
                }
                localBytes += v.download == .notDownloaded ? 0 : size
                if checked % 200 == 0 { progress?(checked, eligibleBytes, url.deletingLastPathComponent().path) }

                guard CloudRules.verdict(v) == .eligible, size > 0 else { continue }
                guard url.path.hasPrefix(rootPath + "/") else { continue }
                let relative = String(url.path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let parts = relative.split(separator: "/", maxSplits: 1)
                guard let first = parts.first else { continue }
                let groupName: String
                let groupPath: String
                if let label = root.groupLabel {
                    groupName = label
                    groupPath = rootPath
                } else {
                    groupName = String(first)
                    groupPath = (rootPath as NSString).appendingPathComponent(String(first))
                }
                let file = CloudFile(path: url.path, name: url.lastPathComponent, sizeBytes: size,
                                     lastOpened: v.lastOpened, modificationDate: v.modificationDate,
                                     isShared: v.isShared, isPackage: v.isPackage)
                groups[groupPath, default: CloudGroup(id: groupPath, name: groupName, path: groupPath, files: [])]
                    .files.append(file)
                eligibleBytes += size
            }

            let sorted = groups.values.map { group -> CloudGroup in
                var g = group
                g.files.sort { $0.sizeBytes > $1.sizeBytes }
                return g
            }
            let key = root.providerName + "|" + root.kind.rawValue
            if var existing = byProvider[key] {
                existing.groups += sorted
                existing.localBytes += localBytes
                existing.isSupported = existing.isSupported || sawCloudStatus
                byProvider[key] = existing
            } else {
                order.append(key)
                byProvider[key] = CloudProvider(name: root.providerName, kind: root.kind, rootPaths: [root.path],
                                                groups: sorted, localBytes: localBytes,
                                                // iCloud always reports status; a File Provider cloud that
                                                // never does is information only.
                                                isSupported: root.kind == .iCloud || sawCloudStatus)
            }
        }
        progress?(checked, eligibleBytes, "")
        let providers = order.compactMap { key -> CloudProvider? in
            guard var p = byProvider[key] else { return nil }
            p.groups.sort { $0.sizeBytes > $1.sizeBytes }
            return p
        }
        return CloudScanResult(providers: providers, finishedAt: Date())
    }
}

// MARK: - Acting

enum CloudEvictor {
    struct Outcome: Sendable {
        var evicted: [CloudFile] = []
        /// Changed since the scan (no longer uploaded, edited, conflicts…): left alone.
        var skipped: [CloudFile] = []
        var errors: [String] = []
        var freedBytes: Int64 { evicted.reduce(0) { $0 + $1.sizeBytes } }
    }

    /// Makes each file online-only, re-checking it right before. Never follows links, never deletes.
    static func makeOnlineOnly(
        _ files: [CloudFile],
        provider values: CloudResourceValueProvider = SystemCloudResourceValues(),
        evict: (URL) throws -> Void = { try FileManager.default.evictUbiquitousItem(at: $0) },
        isInCloud: (String) -> Bool = { CloudScanner.isInCloudFolder($0) },
        isCancelled: @Sendable () -> Bool = { false },
        progress: (@Sendable (Int, String) -> Void)? = nil
    ) -> Outcome {
        var out = Outcome()
        for (index, file) in files.enumerated() {
            if isCancelled() { break }
            progress?(index, file.name)
            let url = URL(fileURLWithPath: file.path)
            guard isInCloud(file.path), CloudRules.stillSafe(file, now: values.values(for: url)) else {
                out.skipped.append(file)
                continue
            }
            do {
                try evict(url)
                out.evicted.append(file)
            } catch {
                out.errors.append("\(file.name): \(error.localizedDescription)")
            }
        }
        return out
    }

    /// "Download Again": asks the cloud to bring back files that are still online-only. Returns how many started.
    static func downloadAgain(
        _ paths: [String],
        provider values: CloudResourceValueProvider = SystemCloudResourceValues(),
        download: (URL) throws -> Void = { try FileManager.default.startDownloadingUbiquitousItem(at: $0) }
    ) -> (started: Int, errors: [String]) {
        var started = 0
        var errors: [String] = []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard let v = values.values(for: url), v.isUbiquitous, !v.isSymlink, v.download == .notDownloaded else { continue }
            do {
                try download(url)
                started += 1
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (started, errors)
    }
}
