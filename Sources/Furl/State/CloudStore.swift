import AppKit
import Foundation

/// State for Cloud Cleanup (CloudCleanup board). Scans and evictions run off the main thread.
@MainActor
final class CloudStore: ObservableObject {
    static let shared = CloudStore()

    enum Filter: String, CaseIterable, Identifiable {
        case stale
        case all
        var id: String { rawValue }
    }

    struct Progress: Equatable {
        var checked = 0
        var bytes: Int64 = 0
        var current = ""
    }

    struct RunSummary: Equatable {
        let entryID: UUID?
        let count: Int
        let bytes: Int64
        let paths: [String]
        let skipped: Int
    }

    @Published private(set) var result: CloudScanResult?
    @Published private(set) var isScanning = false
    @Published private(set) var progress = Progress()
    @Published private(set) var isRunning = false
    @Published private(set) var runDone = 0
    @Published private(set) var runTotal = 0
    @Published var filter: Filter = .stale
    @Published var selection: Set<String> = []
    @Published var expanded: Set<String> = []
    /// The toast after a run (with Download Again); cleared when dismissed or undone.
    @Published var lastRun: RunSummary?
    @Published var errorText: String?

    private var scanTask: Task<Void, Never>?

    var hasScanned: Bool { result != nil }

    // MARK: Derived

    func isVisible(_ file: CloudFile, now: Date = Date()) -> Bool {
        filter == .all || CloudRules.isStale(file.lastOpened, now: now)
    }

    func visibleFiles(in group: CloudGroup) -> [CloudFile] {
        let now = Date()
        return group.files.filter { isVisible($0, now: now) }
    }

    func visibleGroups(in provider: CloudProvider) -> [CloudGroup] {
        provider.groups
            .map { g -> CloudGroup in var g = g; g.files = visibleFiles(in: g); return g }
            .filter { !$0.files.isEmpty }
            .sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// Selected files the current view shows: only those are acted on.
    var selectedFiles: [CloudFile] {
        guard let result else { return [] }
        let now = Date()
        return result.allFiles.filter { selection.contains($0.path) && isVisible($0, now: now) }
    }

    var selectedBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.sizeBytes } }

    /// Sidebar badge: what the default view offers (files not opened in 30+ days). Worked out once per scan,
    /// because the sidebar reads it on every render.
    private(set) var staleBytes: Int64 = 0

    func staleBytes(in provider: CloudProvider) -> Int64 {
        let now = Date()
        return provider.groups.flatMap(\.files).filter { CloudRules.isStale($0.lastOpened, now: now) }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    func eligibleBytes(in provider: CloudProvider) -> Int64 {
        provider.groups.reduce(0) { $0 + $1.sizeBytes }
    }

    func groupCount(_ filter: Filter) -> Int {
        guard let result else { return 0 }
        let now = Date()
        return result.supported.flatMap(\.groups).filter { group in
            group.files.contains { filter == .all || CloudRules.isStale($0.lastOpened, now: now) }
        }.count
    }

    enum CheckState { case on, off, mixed }

    func checkState(_ files: [CloudFile]) -> CheckState {
        let picked = files.filter { selection.contains($0.path) }.count
        if picked == 0 { return .off }
        return picked == files.count ? .on : .mixed
    }

    func toggle(_ files: [CloudFile]) {
        if checkState(files) == .on {
            selection.subtract(files.map(\.path))
        } else {
            selection.formUnion(files.map(\.path))
        }
    }

    /// "Select not opened in 30+ days" on a provider: back to the default picks for it.
    func selectDefault(in provider: CloudProvider) {
        let now = Date()
        let files = provider.groups.flatMap(\.files)
        selection.subtract(files.map(\.path))
        selection.formUnion(files.filter { CloudRules.isDefaultSelected($0, now: now) }.map(\.path))
    }

    // MARK: Scan

    func scanIfNeeded() {
        if result == nil && !isScanning { scan() }
    }

    func scan() {
        guard !isScanning, !isRunning else { return }
        isScanning = true
        progress = Progress()
        scanTask = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> CloudScanResult in
                // Off the main actor: a slow File Provider mount can stall even listing the roots.
                let roots = CloudScanner.discoverRoots()
                return CloudScanner.scan(roots: roots, isCancelled: { Task.isCancelled }) { checked, bytes, current in
                    Task { @MainActor in
                        CloudStore.shared.progress = Progress(checked: checked, bytes: bytes, current: current)
                    }
                }
            }.value
            apply(result)
        }
    }

    private func apply(_ result: CloudScanResult) {
        let now = Date()
        self.result = result
        staleBytes = result.allFiles.filter { CloudRules.isStale($0.lastOpened, now: now) }.reduce(0) { $0 + $1.sizeBytes }
        selection = Set(result.allFiles.filter { CloudRules.isDefaultSelected($0, now: now) }.map(\.path))
        expanded = []
        isScanning = false
    }

    // MARK: Run

    func makeSelectedOnlineOnly() {
        let files = selectedFiles
        guard !files.isEmpty, !isRunning else { return }
        isRunning = true
        runDone = 0
        runTotal = files.count
        errorText = nil
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                CloudEvictor.makeOnlineOnly(files, progress: { done, _ in
                    Task { @MainActor in CloudStore.shared.runDone = done }
                })
            }.value
            finish(outcome)
        }
    }

    private func finish(_ outcome: CloudEvictor.Outcome) {
        isRunning = false
        let paths = outcome.evicted.map(\.path)
        let entryID = ActivityLog.shared.recordCloud(count: outcome.evicted.count, bytes: outcome.freedBytes,
                                                     providers: providerNames(for: paths), paths: paths,
                                                     skipped: outcome.skipped.count)
        if !outcome.evicted.isEmpty {
            lastRun = RunSummary(entryID: entryID, count: outcome.evicted.count, bytes: outcome.freedBytes,
                                 paths: paths, skipped: outcome.skipped.count)
        }
        if !outcome.errors.isEmpty {
            errorText = "Couldn’t make \(outcome.errors.count) file\(outcome.errors.count == 1 ? "" : "s") online-only: "
                + outcome.errors.prefix(3).joined(separator: "; ")
        }
        // Drop what was freed (and what changed) from the list without a full rescan.
        let gone = Set(paths).union(outcome.skipped.map(\.path))
        if var result {
            result.providers = result.providers.map { provider in
                var p = provider
                p.groups = p.groups.map { g in var g = g; g.files.removeAll { gone.contains($0.path) }; return g }
                    .filter { !$0.files.isEmpty }
                p.localBytes = max(0, p.localBytes - outcome.freedBytes)
                return p
            }
            staleBytes = result.allFiles.filter { CloudRules.isStale($0.lastOpened, now: Date()) }
                .reduce(0) { $0 + $1.sizeBytes }
            self.result = result
        }
        selection.subtract(gone)
        AppServices.state.refreshDiskInfo()
    }

    func providerNames(for paths: [String]) -> [String] {
        guard let result else { return [] }
        let set = Set(paths)
        return result.supported.filter { p in p.groups.contains { $0.files.contains { set.contains($0.path) } } }.map(\.name)
    }

    /// The toast's Download Again: goes through History so the entry is marked too.
    func downloadAgainLastRun() async {
        guard let run = lastRun else { return }
        lastRun = nil
        if let id = run.entryID, let entry = ActivityLog.shared.entries.first(where: { $0.id == id }) {
            await ActivityLog.shared.undo(entry, state: AppServices.state, compress: AppServices.compress)
        } else {
            _ = await Self.downloadAgain(run.paths)
        }
    }

    /// Starts downloads off the main thread; the files come back as the cloud sends them.
    nonisolated static func downloadAgain(_ paths: [String]) async -> (started: Int, errors: [String]) {
        await Task.detached(priority: .userInitiated) { CloudEvictor.downloadAgain(paths) }.value
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
