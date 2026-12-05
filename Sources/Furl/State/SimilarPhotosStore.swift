import AppKit
import Foundation

/// State for the Similar photos tab of Duplicates. Scans run off the main actor and can be stopped;
/// removal goes through `AppState.delete`, so it uses the Trash setting, the protected-path list, the
/// size/date re-check and History (with Put Back) like every other section.
@MainActor
final class SimilarPhotosStore: ObservableObject {
    static let shared = SimilarPhotosStore()

    private static let rootsKey = "similarPhotoRoots"

    @Published var roots: [String] {
        didSet { UserDefaults.standard.set(roots, forKey: Self.rootsKey) }
    }
    @Published private(set) var groups: [SimilarPhotoGroup] = []
    @Published private(set) var screenshots: [SimilarPhoto] = []
    @Published private(set) var photoLibraries: [String] = []
    @Published var selection = Set<String>()
    @Published private(set) var isScanning = false
    @Published private(set) var hasScanned = false
    @Published private(set) var phase = ""
    @Published private(set) var stepsDone = 0
    @Published private(set) var stepsTotal = 0
    @Published private(set) var lastScanSeconds: Double?

    private var progress: ScanProgress?
    /// Size and date of every listed file when the scan found it; re-checked right before removal.
    private var stamps: [String: CleanupStamp] = [:]

    init(defaults: UserDefaults = .standard) {
        roots = defaults.stringArray(forKey: Self.rootsKey) ?? SimilarPhotoScanner.defaultRoots()
    }

    var allPhotos: [SimilarPhoto] { groups.flatMap(\.photos) + screenshots }
    /// Everything that can be ticked (keepers can't).
    var selectableCount: Int { groups.reduce(0) { $0 + $1.photos.count - 1 } + screenshots.count }
    var selectedBytes: Int64 { allPhotos.filter { selection.contains($0.path) }.reduce(0) { $0 + $1.sizeBytes } }
    var screenshotBytes: Int64 { screenshots.reduce(0) { $0 + $1.sizeBytes } }
    var reclaimableBytes: Int64 { groups.reduce(0) { $0 + $1.reclaimableBytes } + screenshotBytes }
    var isEmpty: Bool { groups.isEmpty && screenshots.isEmpty }

    // MARK: - Scanning

    func scan(state: AppState) async {
        guard !isScanning else { return }
        isScanning = true
        phase = ""
        stepsDone = 0
        stepsTotal = 0
        let progress = ScanProgress()
        self.progress = progress
        let roots = roots
        let excluded = state.excludedScanRoots
        let poller = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.phase = progress.phase
                let steps = progress.steps
                self?.stepsDone = steps.done
                self?.stepsTotal = steps.total
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        let started = Date()
        let index = await ScanIndexCache.shared.homeIndex(progress: progress)
        let outcome: (SimilarPhotosResult, [String: CleanupStamp])? = progress.isCancelled ? nil : await Task.detached(priority: .userInitiated) {
            let result = ScanIndexContext.$index.withValue(index) {
                SimilarPhotoScanner.scan(roots: roots, excluded: excluded, progress: progress)
            }
            var stamps: [String: CleanupStamp] = [:]
            for photo in result.groups.flatMap(\.photos) + result.screenshots {
                if let stamp = CleanupStamp.read(photo.path, includeSize: true), stamp.size == photo.sizeBytes {
                    stamps[photo.path] = stamp
                }
            }
            return (result, stamps)
        }.value
        poller.cancel()

        // Stopped: keep whatever the last finished scan showed.
        if let (result, stamps) = outcome, !progress.isCancelled {
            groups = result.groups
            screenshots = result.screenshots
            photoLibraries = result.photoLibraries
            self.stamps = stamps
            // Only very close copies start ticked; Review matches and screenshots never do.
            selection = Set(groups.flatMap(\.closePaths))
            hasScanned = true
            lastScanSeconds = Date().timeIntervalSince(started)
        }
        self.progress = nil
        isScanning = false
    }

    func stopScan() { progress?.cancel() }

    // MARK: - Selection

    func selectCloseMatches() { selection = Set(groups.flatMap(\.closePaths)) }
    func selectAllScreenshots() { selection.formUnion(screenshots.map(\.path)) }

    func toggle(_ path: String) {
        if selection.contains(path) { selection.remove(path) } else { selection.insert(path) }
    }

    // MARK: - Folders

    func addRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !roots.contains(url.path) { roots.append(url.path) }
    }

    func removeRoot(_ path: String) { roots.removeAll { $0 == path } }
    func resetRoots() { roots = SimilarPhotoScanner.defaultRoots() }

    // MARK: - Removing

    /// What the next removal would do: the ticked photos, minus any group's keeper (never removed) and
    /// minus whole groups whose keeper changed or vanished since the scan (then nothing in it is safe to
    /// call a copy).
    nonisolated static func plan(groups: [SimilarPhotoGroup], screenshots: [SimilarPhoto], selection: Set<String>,
                                 keeperIsUnchanged: (SimilarPhoto) -> Bool) -> (paths: [String], keptInstead: Int) {
        var paths: [String] = []
        var keptInstead = 0
        for group in groups {
            let chosen = group.photos.filter { selection.contains($0.path) && group.match($0) != .keeper }
            guard !chosen.isEmpty else { continue }
            guard let keeper = group.keeper, keeperIsUnchanged(keeper) else {
                keptInstead += chosen.count
                continue
            }
            paths += chosen.map(\.path)
        }
        paths += screenshots.filter { selection.contains($0.path) }.map(\.path)
        return (paths, keptInstead)
    }

    func removeSelected(state: AppState) async {
        let stamps = stamps
        let (paths, keptInstead) = await Task.detached(priority: .userInitiated) { [groups, screenshots, selection] in
            Self.plan(groups: groups, screenshots: screenshots, selection: selection) { keeper in
                CleanupRecheck.passes(CleanupItem(path: keeper.path), stamps: stamps)
            }
        }.value
        state.noteSkippedSinceScan(keptInstead, in: "Similar photos (kept photo changed)")
        guard !paths.isEmpty else {
            if keptInstead > 0 { state.showNothingCleaned(rescan: [.duplicates]) }
            return
        }
        let result = await state.delete(paths.map { CleanupItem(path: $0) }, stamps: stamps, context: "Similar photos")
        state.applyDeletionResult(result, label: "similar photo(s)", section: .duplicates, extraSkipped: keptInstead)
        prune()
    }

    /// Drops photos that are gone from disk; a group left with only its keeper goes too.
    func prune() {
        let fm = FileManager.default
        func exists(_ p: SimilarPhoto) -> Bool { fm.fileExists(atPath: p.path) }
        groups = groups.compactMap { group in
            var g = group
            g.photos = group.photos.filter(exists)
            guard g.keeper != nil, g.photos.count > 1 else { return nil }
            return g
        }
        screenshots = screenshots.filter(exists)
        selection.formIntersection(Set(allPhotos.map(\.path)))
    }
}
