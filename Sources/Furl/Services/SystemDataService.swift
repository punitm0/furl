import Foundation

/// Reads the parts macOS lumps into "System Data" so the Overview can explain them. Everything is
/// local: `tmutil` and `diskutil` through `ShellRunner` with argument arrays, `sysctl` for swap, and a
/// walk of ~/Library/Application Support that never follows symlinks. No root, no network.
enum SystemDataService {

    // MARK: Local Time Machine snapshots

    struct LocalSnapshots: Sendable, Equatable {
        let names: [String]
        /// Newest snapshot date parsed from its name, if any name had one.
        let newest: Date?
        var count: Int { names.count }
    }

    /// `tmutil listlocalsnapshots /`. Nil when tmutil failed (not the same as "none").
    static func localSnapshots() -> LocalSnapshots? {
        let out = ShellRunner.run("/usr/bin/tmutil", arguments: ["listlocalsnapshots", "/"], timeout: 20)
        guard out.exitCode == 0, !out.timedOut, !out.stdoutUndecodable else { return nil }
        return parseLocalSnapshots(out.stdout)
    }

    /// Parses `tmutil listlocalsnapshots` output. Newer macOS prints a "Snapshots for disk /:" header
    /// and full names (`com.apple.TimeMachine.2024-05-01-101530.local`); older versions printed bare
    /// dates. Anything else on a line is ignored.
    static func parseLocalSnapshots(_ text: String) -> LocalSnapshots {
        var names: [String] = []
        var dates: [Date] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasSuffix(":") else { continue }
            if let date = snapshotDate(in: line) {
                names.append(line)
                dates.append(date)
            } else if line.hasPrefix("com.apple.TimeMachine.") {
                names.append(line)
            }
        }
        return LocalSnapshots(names: names, newest: dates.max())
    }

    /// The `yyyy-MM-dd-HHmmss` stamp inside a snapshot name, read as local time.
    static func snapshotDate(in name: String) -> Date? {
        guard let range = name.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        formatter.isLenient = false
        return formatter.date(from: String(name[range]))
    }

    enum ThinResult: Sendable, Equatable {
        /// Re-checked right before acting: nothing left to thin.
        case nothingToThin
        case thinned(before: Int, after: Int)
        case failed(String)
    }

    /// Asks macOS to thin local snapshots, letting it pick which to remove. Re-lists first and does
    /// nothing if there are none. `tmutil thinlocalsnapshots` needs no admin rights.
    static func thinLocalSnapshots(purgeBytes: Int64) -> ThinResult {
        guard let before = localSnapshots() else { return .failed("Furl couldn't ask Time Machine for snapshots.") }
        guard before.count > 0 else { return .nothingToThin }
        let amount = max(purgeBytes, 1_000_000_000)
        let out = ShellRunner.run("/usr/bin/tmutil",
                                  arguments: ["thinlocalsnapshots", "/", String(amount), "4"],
                                  timeout: 120)
        guard out.exitCode == 0, !out.timedOut else {
            let reason = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(reason.isEmpty ? "Time Machine didn't thin snapshots." : reason)
        }
        let after = localSnapshots()?.count ?? before.count
        return .thinned(before: before.count, after: after)
    }

    // MARK: System volumes (macOS vs VM)

    struct SystemVolumes: Sendable, Equatable {
        /// System, Preboot, Recovery, Update and any other non-Data role.
        let macOSBytes: Int64
        /// The VM volume: swap files and the sleep image.
        let vmBytes: Int64
    }

    static func systemVolumes() -> SystemVolumes? {
        let info = ShellRunner.run("/usr/sbin/diskutil", arguments: ["info", "-plist", "/"], timeout: 10)
        guard info.exitCode == 0,
              let infoPlist = plist(info.stdout),
              let container = infoPlist["APFSContainerReference"] as? String else { return nil }
        let list = ShellRunner.run("/usr/sbin/diskutil", arguments: ["apfs", "list", "-plist", container], timeout: 10)
        guard list.exitCode == 0,
              let listPlist = plist(list.stdout),
              let containers = listPlist["Containers"] as? [[String: Any]],
              let match = containers.first(where: { ($0["ContainerReference"] as? String) == container }),
              let volumes = match["Volumes"] as? [[String: Any]] else { return nil }
        return groupVolumes(volumes)
    }

    /// Splits the container's volumes by role: VM on its own, Data skipped, everything else is macOS.
    static func groupVolumes(_ volumes: [[String: Any]]) -> SystemVolumes? {
        var macOS: Int64 = 0, vm: Int64 = 0, sawAny = false
        for volume in volumes {
            let roles = volume["Roles"] as? [String] ?? []
            guard !roles.isEmpty, !roles.contains("Data") else { continue }
            let bytes = (volume["CapacityInUse"] as? Int64) ?? (volume["CapacityInUse"] as? Int).map(Int64.init) ?? 0
            sawAny = true
            if roles.contains("VM") { vm += bytes } else { macOS += bytes }
        }
        return sawAny ? SystemVolumes(macOSBytes: macOS, vmBytes: vm) : nil
    }

    /// Swap in use right now, from `vm.swapusage`.
    static func swapUsedBytes() -> Int64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return Int64(usage.xsu_used)
    }

    // MARK: Application Support

    struct FolderSize: Sendable, Equatable, Identifiable {
        let path: String
        let name: String
        let bytes: Int64
        var id: String { path }
    }

    struct AppDataSummary: Sendable, Equatable {
        let folders: [FolderSize]
        let totalBytes: Int64
        /// Top-level entries Furl couldn't open, usually because Full Disk Access is off.
        let unreadableCount: Int
    }

    static var applicationSupportURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// Sizes each top-level entry of ~/Library/Application Support. Symlinks are skipped, never followed.
    static func applicationSupport(at root: URL = applicationSupportURL) -> AppDataSummary {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isReadableKey]
        guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: []) else {
            return AppDataSummary(folders: [], totalBytes: 0, unreadableCount: 1)
        }
        let entries = children.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true }
        let box = ConcurrentResults<Int64>(count: entries.count, initial: -1)
        DispatchQueue.concurrentPerform(iterations: entries.count) { i in
            let url = entries[i]
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDir, (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil { return } // unreadable: stays -1
            box.set(i, FileSizeHelper.directorySize(at: url))
        }
        let sizes = box.values
        var folders: [FolderSize] = []
        var unreadable = 0
        for (i, url) in entries.enumerated() {
            if sizes[i] < 0 { unreadable += 1; continue }
            folders.append(FolderSize(path: url.path, name: url.lastPathComponent, bytes: sizes[i]))
        }
        return summarize(folders, unreadableCount: unreadable)
    }

    static func summarize(_ folders: [FolderSize], unreadableCount: Int) -> AppDataSummary {
        let sorted = folders.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
        return AppDataSummary(folders: sorted, totalBytes: sorted.reduce(0) { $0 + $1.bytes }, unreadableCount: unreadableCount)
    }

    private static func plist(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}

// MARK: - Grouping for the sheet

/// The App data list as the sheet shows it: biggest folders first, leftovers of removed apps flagged,
/// the rest folded into one line.
struct AppDataGrouping: Equatable {
    struct Row: Equatable, Identifiable {
        let folder: SystemDataService.FolderSize
        /// The folder belongs to an app that's no longer installed (from the Apps scan).
        let isLeftover: Bool
        var id: String { folder.path }
    }

    let rows: [Row]
    let hiddenCount: Int
    let hiddenBytes: Int64
    let leftoverCount: Int
    let leftoverBytes: Int64

    /// - Parameters:
    ///   - leftoverPaths: Application Support paths the Apps scan matched to removed apps.
    ///   - limit: rows to show; leftovers always show even past the limit so none hide in "more".
    init(summary: SystemDataService.AppDataSummary, leftoverPaths: Set<String>, limit: Int = 6) {
        let normalized = Set(leftoverPaths.map { ($0 as NSString).standardizingPath })
        let all = summary.folders.map { Row(folder: $0, isLeftover: normalized.contains(($0.path as NSString).standardizingPath)) }
        var shown: [Row] = []
        var hidden: [Row] = []
        for row in all {
            if shown.count < limit || row.isLeftover { shown.append(row) } else { hidden.append(row) }
        }
        rows = shown
        hiddenCount = hidden.count
        hiddenBytes = hidden.reduce(0) { $0 + $1.folder.bytes }
        let leftovers = all.filter(\.isLeftover)
        leftoverCount = leftovers.count
        leftoverBytes = leftovers.reduce(0) { $0 + $1.folder.bytes }
    }
}
