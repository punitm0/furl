import XCTest
@testable import Furl

/// A fake cloud: values keyed by path. Paths not listed read as plain local files.
private final class FakeCloud: CloudResourceValueProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var table: [String: CloudItemValues] = [:]

    /// Keyed by real path: the scanner sees /private/var where TempDir says /var.
    subscript(path: String) -> CloudItemValues? {
        get { lock.lock(); defer { lock.unlock() }; return table[CloudScanner.realPath(path)] }
        set { lock.lock(); table[CloudScanner.realPath(path)] = newValue; lock.unlock() }
    }

    func values(for url: URL) -> CloudItemValues? {
        if let v = self[url.path] { return v }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return CloudItemValues(isDirectory: isDir.boolValue)
    }
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

/// Downloaded, uploaded, no conflicts: the one state Furl offers.
private func uploaded(_ bytes: Int64 = 1_000_000, opened: Date? = daysAgo(90), shared: Bool = false) -> CloudItemValues {
    CloudItemValues(isUbiquitous: true, download: .current, isUploaded: true, isShared: shared,
                    allocatedBytes: bytes, accessDate: opened, modificationDate: opened.map { $0.addingTimeInterval(-60) })
}

final class CloudRulesTests: XCTestCase {
    func testOnlyDownloadedAndUploadedFilesAreEligible() {
        XCTAssertEqual(CloudRules.verdict(uploaded()), .eligible)

        var notUploaded = uploaded(); notUploaded.isUploaded = false
        XCTAssertEqual(CloudRules.verdict(notUploaded), .notConfirmed)

        var unknownUpload = uploaded(); unknownUpload.isUploaded = nil
        XCTAssertEqual(CloudRules.verdict(unknownUpload), .notConfirmed, "a provider that doesn't say is never trusted")

        var uploading = uploaded(); uploading.isUploading = true
        XCTAssertEqual(CloudRules.verdict(uploading), .notConfirmed)

        var conflict = uploaded(); conflict.hasUnresolvedConflicts = true
        XCTAssertEqual(CloudRules.verdict(conflict), .notConfirmed)

        var excluded = uploaded(); excluded.isExcludedFromSync = true
        XCTAssertEqual(CloudRules.verdict(excluded), .notConfirmed)

        var stale = uploaded(); stale.download = .downloaded
        XCTAssertEqual(CloudRules.verdict(stale), .notConfirmed, "an older local copy isn't the cloud's version")

        var unknownDownload = uploaded(); unknownDownload.download = .unknown
        XCTAssertEqual(CloudRules.verdict(unknownDownload), .notConfirmed)
    }

    func testOnlineOnlyLocalLinksAndFoldersAreNotOffered() {
        var online = uploaded(); online.download = .notDownloaded
        XCTAssertEqual(CloudRules.verdict(online), .alreadyOnlineOnly)

        var local = uploaded(); local.isUbiquitous = false
        XCTAssertEqual(CloudRules.verdict(local), .notCloud)

        var link = uploaded(); link.isSymlink = true
        XCTAssertEqual(CloudRules.verdict(link), .notCloud)

        var hidden = uploaded(); hidden.isHidden = true
        XCTAssertEqual(CloudRules.verdict(hidden), .notCloud)

        var folder = uploaded(); folder.isDirectory = true
        XCTAssertEqual(CloudRules.verdict(folder), .notCloud)

        var package = uploaded(); package.isDirectory = true; package.isPackage = true
        XCTAssertEqual(CloudRules.verdict(package), .eligible, "a package (a .pages file) is one document")
    }

    func testAgeFilter() {
        XCTAssertTrue(CloudRules.isStale(daysAgo(30), now: now))
        XCTAssertTrue(CloudRules.isStale(daysAgo(400), now: now))
        XCTAssertFalse(CloudRules.isStale(daysAgo(29.9), now: now))
        XCTAssertFalse(CloudRules.isStale(now, now: now))
        XCTAssertFalse(CloudRules.isStale(nil, now: now), "an unknown date is treated as recent")
        XCTAssertTrue(CloudRules.isStale(daysAgo(8), now: now, days: 7))
    }

    func testLastOpenedIsTheLaterOfAccessAndChange() {
        let v = CloudItemValues(accessDate: daysAgo(100), modificationDate: daysAgo(3))
        XCTAssertEqual(v.lastOpened, daysAgo(3))
        XCTAssertEqual(CloudItemValues(accessDate: daysAgo(5)).lastOpened, daysAgo(5))
        XCTAssertNil(CloudItemValues().lastOpened)
    }

    func testDefaultSelectionSkipsRecentAndSharedFiles() {
        func file(_ opened: Date?, shared: Bool = false) -> CloudFile {
            CloudFile(path: "/x/\(UUID())", name: "f", sizeBytes: 1, lastOpened: opened, modificationDate: nil,
                      isShared: shared, isPackage: false)
        }
        XCTAssertTrue(CloudRules.isDefaultSelected(file(daysAgo(45)), now: now))
        XCTAssertFalse(CloudRules.isDefaultSelected(file(daysAgo(10)), now: now))
        XCTAssertFalse(CloudRules.isDefaultSelected(file(daysAgo(45), shared: true), now: now))
        XCTAssertFalse(CloudRules.isDefaultSelected(file(nil), now: now))
    }

    func testRecheckRefusesFilesThatChangedSinceTheScan() {
        let v = uploaded(5_000)
        let file = CloudFile(path: "/x/a", name: "a", sizeBytes: 5_000, lastOpened: v.lastOpened,
                             modificationDate: v.modificationDate, isShared: false, isPackage: false)
        XCTAssertTrue(CloudRules.stillSafe(file, now: v))
        XCTAssertFalse(CloudRules.stillSafe(file, now: nil), "gone or unreadable")

        var edited = v; edited.modificationDate = now
        XCTAssertFalse(CloudRules.stillSafe(file, now: edited))
        var grew = v; grew.allocatedBytes = 6_000
        XCTAssertFalse(CloudRules.stillSafe(file, now: grew))
        var pending = v; pending.isUploaded = false
        XCTAssertFalse(CloudRules.stillSafe(file, now: pending))
        var conflict = v; conflict.hasUnresolvedConflicts = true
        XCTAssertFalse(CloudRules.stillSafe(file, now: conflict))
    }

    func testProviderNames() {
        XCTAssertEqual(CloudScanner.providerName(forCloudStorageFolder: "GoogleDrive-someone@example.com"), "Google Drive")
        XCTAssertEqual(CloudScanner.providerName(forCloudStorageFolder: "OneDrive-Personal"), "OneDrive")
        XCTAssertEqual(CloudScanner.providerName(forCloudStorageFolder: "Dropbox"), "Dropbox")
        XCTAssertEqual(CloudScanner.providerName(forCloudStorageFolder: "Box-Box"), "Box")
        XCTAssertEqual(CloudScanner.providerName(forCloudStorageFolder: "SomeCloud-Work"), "SomeCloud")
    }
}

final class CloudScannerTests: XCTestCase {
    private func makeTree(_ dir: TempDir, _ files: [String]) throws {
        for name in files {
            let path = dir.file(name)
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try "x".write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    func testScanKeepsOnlyEligibleFilesGroupedByTopFolder() throws {
        let dir = try TempDir()
        try makeTree(dir, ["Desktop/a.mov", "Desktop/sub/b.pdf", "Documents/c.key", "Documents/pending.doc",
                           "Archive/online.zip", "loose.jpg", "Local/notcloud.txt"])
        let cloud = FakeCloud()
        cloud[dir.file("Desktop/a.mov")] = uploaded(4_000)
        cloud[dir.file("Desktop/sub/b.pdf")] = uploaded(1_000, opened: daysAgo(2))
        cloud[dir.file("Documents/c.key")] = uploaded(2_000, shared: true)
        var pending = uploaded(9_000); pending.isUploaded = false
        cloud[dir.file("Documents/pending.doc")] = pending
        var online = uploaded(); online.download = .notDownloaded; online.allocatedBytes = 0
        cloud[dir.file("Archive/online.zip")] = online
        cloud[dir.file("loose.jpg")] = uploaded(500)

        let result = CloudScanner.scan(roots: [CloudRoot(providerName: "iCloud Drive", kind: .iCloud, path: dir.path)],
                                       provider: cloud)
        XCTAssertEqual(result.providers.count, 1)
        let provider = try XCTUnwrap(result.providers.first)
        XCTAssertTrue(provider.isSupported)
        XCTAssertEqual(provider.groups.map(\.name), ["Desktop", "Documents", "loose.jpg"], "largest group first")
        XCTAssertEqual(provider.groups[0].files.map(\.name), ["a.mov", "b.pdf"])
        XCTAssertEqual(provider.groups[0].sizeBytes, 5_000)
        XCTAssertTrue(provider.groups[1].isShared)
        XCTAssertEqual(Set(result.allFiles.map(\.name)), ["a.mov", "b.pdf", "c.key", "loose.jpg"],
                       "not uploaded, online-only and local files are left out")
        // Everything stored here counts toward the provider's local size, eligible or not.
        XCTAssertEqual(provider.localBytes, 4_000 + 1_000 + 2_000 + 9_000 + 500 + 0)

        let picked = result.allFiles.filter { CloudRules.isDefaultSelected($0, now: Date()) }.map(\.name)
        XCTAssertEqual(Set(picked), ["a.mov", "loose.jpg"], "recent and shared files aren't picked for you")
    }

    func testFileProviderThatNeverReportsUploadStatusIsInfoOnly() throws {
        let dir = try TempDir()
        try makeTree(dir, ["Work/report.pdf"])
        let cloud = FakeCloud()
        var silent = uploaded(3_000); silent.isUploaded = nil
        cloud[dir.file("Work/report.pdf")] = silent
        let result = CloudScanner.scan(roots: [CloudRoot(providerName: "Google Drive", kind: .fileProvider, path: dir.path)],
                                       provider: cloud)
        let provider = try XCTUnwrap(result.providers.first)
        XCTAssertFalse(provider.isSupported)
        XCTAssertTrue(result.allFiles.isEmpty)
        XCTAssertEqual(result.unsupported.map(\.name), ["Google Drive"])
        XCTAssertEqual(provider.localBytes, 3_000)
    }

    func testAppDocumentsRootGroupsUnderTheAppName() throws {
        let dir = try TempDir()
        try makeTree(dir, ["Trip.pages", "Notes/plan.pages"])
        let cloud = FakeCloud()
        cloud[dir.file("Trip.pages")] = uploaded(100)
        cloud[dir.file("Notes/plan.pages")] = uploaded(200)
        let result = CloudScanner.scan(
            roots: [CloudRoot(providerName: "iCloud Drive", kind: .iCloud, path: dir.path, groupLabel: "Pages")],
            provider: cloud)
        XCTAssertEqual(result.providers.first?.groups.map(\.name), ["Pages"])
        XCTAssertEqual(result.providers.first?.groups.first?.files.count, 2)
    }
}

final class CloudEvictorTests: XCTestCase {
    func testEvictsOnlyFilesStillSafeAndNeverDeletes() throws {
        let dir = try TempDir()
        let cloud = FakeCloud()
        func entry(_ name: String, _ v: CloudItemValues) -> CloudFile {
            let path = dir.file(name)
            FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
            cloud[path] = v
            return CloudFile(path: path, name: name, sizeBytes: v.allocatedBytes, lastOpened: v.lastOpened,
                             modificationDate: v.modificationDate, isShared: false, isPackage: false)
        }
        let ok = entry("ok.mov", uploaded(4_000))
        let changed = entry("changed.doc", uploaded(1_000))
        var edited = uploaded(1_000); edited.isUploaded = false
        cloud[changed.path] = edited

        var evicted: [String] = []
        let outcome = CloudEvictor.makeOnlineOnly([ok, changed], provider: cloud, evict: { evicted.append($0.path) },
                                                  isInCloud: { _ in true })
        XCTAssertEqual(evicted, [ok.path])
        XCTAssertEqual(outcome.evicted.map(\.path), [ok.path])
        XCTAssertEqual(outcome.skipped.map(\.path), [changed.path])
        XCTAssertEqual(outcome.freedBytes, 4_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ok.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: changed.path))
    }

    func testEvictionErrorsAreReported() throws {
        let cloud = FakeCloud()
        let v = uploaded(10)
        cloud["/nowhere/a"] = v
        let file = CloudFile(path: "/nowhere/a", name: "a", sizeBytes: 10, lastOpened: v.lastOpened,
                             modificationDate: v.modificationDate, isShared: false, isPackage: false)
        struct Failure: Error {}
        let outcome = CloudEvictor.makeOnlineOnly([file], provider: cloud, evict: { _ in throw Failure() },
                                                  isInCloud: { _ in true })
        XCTAssertTrue(outcome.evicted.isEmpty)
        XCTAssertEqual(outcome.errors.count, 1)
    }

    func testNothingOutsideTheCloudFoldersIsEverEvicted() throws {
        let dir = try TempDir()
        let path = dir.file("doc.pdf")
        FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
        let cloud = FakeCloud()
        let v = uploaded(10)
        cloud[path] = v
        let file = CloudFile(path: path, name: "doc.pdf", sizeBytes: 10, lastOpened: v.lastOpened,
                             modificationDate: v.modificationDate, isShared: false, isPackage: false)
        var evicted = 0
        let outcome = CloudEvictor.makeOnlineOnly([file], provider: cloud, evict: { _ in evicted += 1 })
        XCTAssertEqual(evicted, 0)
        XCTAssertEqual(outcome.skipped.count, 1)

        let home = NSHomeDirectory()
        XCTAssertTrue(CloudScanner.isInCloudFolder(home + "/Library/Mobile Documents/com~apple~CloudDocs/a.pdf"))
        XCTAssertTrue(CloudScanner.isInCloudFolder(home + "/Library/CloudStorage/Dropbox/a.pdf"))
        XCTAssertFalse(CloudScanner.isInCloudFolder(home + "/Documents/a.pdf"))
        XCTAssertFalse(CloudScanner.isInCloudFolder(home + "/Library/Mobile Documents"), "the folder itself never")
        XCTAssertFalse(CloudScanner.isInCloudFolder(home + "/Library/CloudStorageX/a.pdf"))
    }

    func testDownloadAgainOnlyAsksForOnlineOnlyFiles() {
        let cloud = FakeCloud()
        var online = uploaded(); online.download = .notDownloaded
        cloud["/c/online"] = online
        cloud["/c/here"] = uploaded()
        var link = online; link.isSymlink = true
        cloud["/c/link"] = link
        var asked: [String] = []
        let result = CloudEvictor.downloadAgain(["/c/online", "/c/here", "/c/link", "/c/missing"], provider: cloud,
                                                download: { asked.append($0.path) })
        XCTAssertEqual(asked, ["/c/online"])
        XCTAssertEqual(result.started, 1)
    }
}
