import AppKit
import Foundation

/// One launchd job found on disk (StartupItems board). Only the user's own LaunchAgents can be turned off.
struct StartupItem: Identifiable, Hashable, Sendable {
    enum Domain: String, Sendable, Hashable {
        /// `~/Library/LaunchAgents`: the only place Furl acts.
        case user
        /// `/Library/LaunchAgents`: runs for everyone; needs an administrator to change.
        case systemAgent
        /// `/Library/LaunchDaemons`: runs as root; needs an administrator to change.
        case systemDaemon

        var isSystem: Bool { self != .user }
    }

    /// Who the job belongs to, from what Furl could prove on disk.
    enum Owner: Hashable, Sendable {
        /// An installed app (its bundle, its program, or its ID matches).
        case app(name: String, bundlePath: String)
        /// No app, but the program it runs is still on disk (a Homebrew service, a CLI tool).
        case program(path: String)
        /// Its program is gone and no installed app matches. `appName` is the app named in the
        /// program's path, when there was one ("Adobe Acrobat" for `/Applications/Adobe Acrobat.app/…`).
        case missing(appName: String?)
        /// The file names no program Furl could check, and no app matches.
        case unknown
    }

    /// Why a row shows a lock instead of Turn Off.
    enum ReadOnlyReason: String, Hashable, Sendable {
        case partOfMacOS
        case needsAdmin
        case unreadable
        case shortcut

        var short: String {
            switch self {
            case .partOfMacOS: return "Part of macOS"
            case .needsAdmin: return "Needs admin"
            case .unreadable: return "Can’t read"
            case .shortcut: return "Shortcut"
            }
        }

        var explanation: String {
            switch self {
            case .partOfMacOS: return "Apple’s own items are part of macOS. Furl never changes them."
            case .needsAdmin: return "It’s in /Library, so changing it needs an administrator. Furl only shows it."
            case .unreadable: return "The file isn’t a valid startup item, so Furl can’t tell what it does."
            case .shortcut: return "The file is a shortcut to a file somewhere else. Furl doesn’t follow shortcuts."
            }
        }
    }

    var id: String { path }
    let path: String
    let domain: Domain
    let label: String?
    /// The program it runs (`Program`, else the first of `ProgramArguments`, else `BundleProgram`).
    let program: String?
    let owner: Owner
    let runAtLoad: Bool
    let keepAlive: Bool
    let startInterval: Int?
    let disabled: Bool
    var isLoaded: Bool
    var isRunning: Bool
    let modified: Date?
    let readOnly: ReadOnlyReason?
    /// What the file looked like when listed; re-checked right before Turn Off.
    let stamp: CleanupStamp?

    /// Left behind by an app that's no longer installed: the main win on this screen.
    var isOrphan: Bool { if case .missing = owner { true } else { false } }

    /// Safe when its app is gone, Check first when it's still here. Nil for macOS's own and unreadable items.
    var tier: RiskTier? {
        if readOnly == .partOfMacOS || readOnly == .unreadable || readOnly == .shortcut { return nil }
        return isOrphan ? .safe : .checkFirst
    }

    var canTurnOff: Bool { readOnly == nil && domain == .user }

    var fileName: String { (path as NSString).lastPathComponent }

    /// Row title: the owning app's name, else the program's file name, else the label's last part.
    var displayName: String {
        switch owner {
        case .app(let name, _): return name
        case .program(let path): return (path as NSString).lastPathComponent
        case .missing, .unknown:
            if let label, let last = label.split(separator: ".").last, !last.isEmpty { return String(last) }
            return (fileName as NSString).deletingPathExtension
        }
    }

    /// The row's second line.
    var detail: String {
        var parts: [String] = [label ?? fileName]
        switch owner {
        case .app(_, let bundlePath): parts.append((bundlePath as NSString).lastPathComponent)
        case .program(let path): parts.append(path)
        case .missing(let appName):
            parts.append(appName.map { "\($0) isn’t installed" } ?? "No installed app matches it")
            parts.append("its program is missing")
        case .unknown: break
        }
        if domain.isSystem { parts.append((path as NSString).deletingLastPathComponent) }
        return parts.joined(separator: " · ")
    }
}

/// A plist's fields that matter here, read from untrusted bytes.
struct LaunchPlist: Equatable, Sendable {
    var label: String?
    var program: String?
    var programArguments: [String] = []
    var bundleProgram: String?
    var associatedBundleIDs: [String] = []
    var runAtLoad = false
    var keepAlive = false
    var startInterval: Int?
    var disabled = false

    /// The program launchd would run, if the file names one.
    var executable: String? { program ?? programArguments.first ?? bundleProgram }
}

enum StartupItemsService {
    /// Real launchd plists are a few KB; anything bigger isn't one.
    static let maxPlistBytes = 256 * 1024
    /// Folders hold dozens of files; this only stops a crafted folder from stalling the scan.
    static let maxFilesPerFolder = 2000

    static let launchctl = "/bin/launchctl"
    /// System Settings › General › Login Items.
    static let loginItemsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!

    static var userAgentsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    // MARK: - Parsing

    /// Parses launchd plist bytes. Nil for anything that isn't a dictionary plist within the size cap.
    /// Only string, bool and integer fields are used; anything of the wrong type is ignored.
    static func parse(_ data: Data) -> LaunchPlist? {
        guard !data.isEmpty, data.count <= maxPlistBytes,
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = object as? [String: Any] else { return nil }
        var plist = LaunchPlist()
        plist.label = cleanString(dict["Label"])
        plist.program = cleanString(dict["Program"])
        if let args = dict["ProgramArguments"] as? [Any] {
            // Stop at the first non-string: launchd would refuse the job anyway.
            plist.programArguments = Array(args.prefix(64).prefix { $0 is String }.compactMap { cleanString($0) })
        }
        plist.bundleProgram = cleanString(dict["BundleProgram"])
        if let one = cleanString(dict["AssociatedBundleIdentifiers"]) {
            plist.associatedBundleIDs = [one]
        } else if let many = dict["AssociatedBundleIdentifiers"] as? [Any] {
            plist.associatedBundleIDs = many.prefix(16).compactMap { cleanString($0) }
        }
        plist.runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
        // KeepAlive is a bool or a dictionary of conditions; either way launchd may restart it.
        if let bool = dict["KeepAlive"] as? Bool { plist.keepAlive = bool } else { plist.keepAlive = dict["KeepAlive"] is [String: Any] }
        if let interval = dict["StartInterval"] as? Int, interval > 0 { plist.startInterval = interval }
        plist.disabled = (dict["Disabled"] as? Bool) ?? false
        return plist
    }

    /// A non-empty string without control characters, at most 1024 characters.
    private static func cleanString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 1024,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return trimmed
    }

    /// A label safe to put in a `gui/<uid>/<label>` service target: reverse-DNS characters only, so a
    /// crafted label can't name some other target.
    static func isUsableLabel(_ label: String) -> Bool {
        guard !label.isEmpty, label.count <= 255, label.first != "." else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_@+")
        return label.unicodeScalars.allSatisfy(allowed.contains)
    }

    static func isAppleLabel(_ label: String?) -> Bool {
        guard let label = label?.lowercased() else { return false }
        return label.hasPrefix("com.apple.")
    }

    /// Reads a regular file without following a symlink at its path, up to the size cap.
    static func readPlistFile(at path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= off_t(maxPlistBytes) else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: maxPlistBytes + 1), data.count <= maxPlistBytes else { return nil }
        return data
    }

    // MARK: - Owners

    /// An installed app, as far as owner matching needs.
    struct AppRecord: Sendable, Hashable {
        let bundleID: String
        let name: String
        let path: String
    }

    /// Reverse-DNS parts that say nothing about the vendor.
    private static let topLevelParts: Set<String> = ["com", "org", "net", "io", "us", "co", "de", "uk", "app", "dev", "ai", "me"]


    /// External volumes and TCC-protected folders: a missing file there may only be out of reach.
    static func mayBeUnreachable(_ path: String) -> Bool {
        if path.hasPrefix("/Volumes/") { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"]
            .contains { path.hasPrefix(home + "/" + $0 + "/") }
    }

    /// Works out who a job belongs to. Errs towards "an app still uses it": an item is only an orphan
    /// when its program is gone AND no installed app matches its bundle, ID, label or vendor.
    static func owner(of plist: LaunchPlist, apps: [AppRecord],
                      appForBundleID: (String) -> AppRecord? = { _ in nil },
                      fileExists: (String) -> Bool) -> StartupItem.Owner {
        let executable = plist.program ?? plist.programArguments.first

        // 1. The program lives inside an app bundle.
        var namedApp: String?
        if let executable, let bundle = appBundlePath(in: executable) {
            if fileExists(bundle) {
                let record = apps.first { $0.path == bundle }
                return .app(name: record?.name ?? appName(fromBundlePath: bundle), bundlePath: bundle)
            }
            namedApp = appName(fromBundlePath: bundle)
        }

        // 2. The app says it owns the job (macOS 13 `AssociatedBundleIdentifiers`), or the label is the app's ID.
        let byID = Dictionary(apps.map { ($0.bundleID.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for id in plist.associatedBundleIDs {
            if let app = byID[id.lowercased()] ?? appForBundleID(id) { return .app(name: app.name, bundlePath: app.path) }
        }
        if let label = plist.label?.lowercased() {
            if let app = byID[label] ?? appForBundleID(label) { return .app(name: app.name, bundlePath: app.path) }
            // "com.vendor.app.helper" belongs to "com.vendor.app"; "com.vendor.app" to "com.vendor.app.mac".
            if let app = apps.first(where: { app in
                let id = app.bundleID.lowercased()
                guard AppUninstallerService.isSpecificBundleID(id) else { return false }
                return label.hasPrefix(id + ".") || (AppUninstallerService.isSpecificBundleID(label) && id.hasPrefix(label + "."))
            }) {
                return .app(name: app.name, bundlePath: app.path)
            }
        }

        // 3. The program is still on disk: a tool, not an orphan.
        if let executable, executable.hasPrefix("/"), namedApp == nil, fileExists(executable) {
            return .program(path: executable)
        }

        // 4. Same vendor as an installed app ("com.google.keystone" with Chrome installed): may be shared.
        if let vendor = vendorKey(plist.label), let app = apps.first(where: { vendorKey($0.bundleID) == vendor }) {
            return .app(name: app.name, bundlePath: app.path)
        }

        // 5. Only a program Furl checked and found missing makes an orphan. A path on another volume or in a
        // privacy-protected folder may just be unmounted or unreadable, so that's not proof the app is gone.
        if let executable, executable.hasPrefix("/"), namedApp == nil, Self.mayBeUnreachable(executable) {
            return .unknown
        }
        if let executable, executable.hasPrefix("/") || namedApp != nil {
            return .missing(appName: namedApp)
        }
        if plist.bundleProgram != nil, !plist.associatedBundleIDs.isEmpty {
            // Its app's bundle is the only place BundleProgram can live, and no app with that ID is installed.
            return .missing(appName: nil)
        }
        return .unknown
    }

    /// `/Applications/Foo.app/Contents/MacOS/foo` → `/Applications/Foo.app` (the outermost bundle).
    static func appBundlePath(in executable: String) -> String? {
        guard executable.hasPrefix("/"), let range = executable.range(of: ".app/", options: .caseInsensitive) else { return nil }
        let bundle = String(executable[..<range.lowerBound]) + ".app"
        // Resolve "..": a crafted path mustn't point outside what it seems to name.
        let standardized = URL(fileURLWithPath: bundle).standardizedFileURL.path
        return standardized.lowercased().hasSuffix(".app") ? standardized : nil
    }

    static func appName(fromBundlePath bundle: String) -> String {
        ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// "com.google.keystone.agent" → "com.google"; nil when the vendor part is generic or missing.
    static func vendorKey(_ identifier: String?) -> String? {
        guard let parts = identifier?.lowercased().split(separator: ".").map(String.init), parts.count >= 3,
              topLevelParts.contains(parts[0]), parts[1].count >= 3, !topLevelParts.contains(parts[1]) else { return nil }
        return parts[0] + "." + parts[1]
    }

    // MARK: - Listing

    struct LoadState: Sendable, Equatable {
        var loaded: Bool
        var running: Bool
        static let off = LoadState(loaded: false, running: false)
    }

    /// Lists every plist in one folder. Pure enough to test: apps, file checks and launchd state come in as arguments.
    static func items(in folder: URL, domain: StartupItem.Domain, apps: [AppRecord],
                      appForBundleID: (String) -> AppRecord? = { _ in nil },
                      fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                      loadState: (String, StartupItem.Domain) -> LoadState?) -> [StartupItem] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        var result: [StartupItem] = []
        for name in names.sorted().prefix(maxFilesPerFolder) where !name.hasPrefix(".") && name.lowercased().hasSuffix(".plist") {
            let path = folder.appendingPathComponent(name).path
            let stamp = CleanupStamp.read(path)
            let modified = stamp?.modified

            if stamp?.kind == .symlink {
                result.append(placeholder(path: path, domain: domain, modified: modified, reason: .shortcut, stamp: stamp))
                continue
            }
            guard stamp?.kind == .file, let data = readPlistFile(at: path), let plist = parse(data),
                  let label = plist.label, isUsableLabel(label) else {
                if stamp?.kind == .file {
                    result.append(placeholder(path: path, domain: domain, modified: modified, reason: .unreadable, stamp: stamp))
                }
                continue
            }

            let owner = owner(of: plist, apps: apps, appForBundleID: appForBundleID, fileExists: fileExists)
            let reason: StartupItem.ReadOnlyReason? = isAppleLabel(label) ? .partOfMacOS : (domain.isSystem ? .needsAdmin : nil)
            let state = loadState(label, domain) ?? .off
            result.append(StartupItem(path: path, domain: domain, label: label, program: plist.executable, owner: owner,
                                      runAtLoad: plist.runAtLoad, keepAlive: plist.keepAlive,
                                      startInterval: plist.startInterval, disabled: plist.disabled,
                                      isLoaded: state.loaded, isRunning: state.running, modified: modified,
                                      readOnly: reason, stamp: stamp))
        }
        return result
    }

    private static func placeholder(path: String, domain: StartupItem.Domain, modified: Date?,
                                    reason: StartupItem.ReadOnlyReason, stamp: CleanupStamp?) -> StartupItem {
        StartupItem(path: path, domain: domain, label: nil, program: nil, owner: .unknown, runAtLoad: false,
                    keepAlive: false, startInterval: nil, disabled: false, isLoaded: false, isRunning: false,
                    modified: modified, readOnly: reason, stamp: stamp)
    }

    /// The Applications folders' apps (system apps included), plus running apps found elsewhere.
    static func installedApps() -> [AppRecord] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var records = AppUninstallerService.listAppBundles(home: home).map {
            AppRecord(bundleID: $0.bundleID, name: $0.name, path: $0.url.path)
        }
        let known = Set(records.map { $0.bundleID.lowercased() })
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, !known.contains(id.lowercased()), let url = app.bundleURL else { continue }
            records.append(AppRecord(bundleID: id, name: app.localizedName ?? appName(fromBundlePath: url.path), path: url.path))
        }
        return records
    }

    /// Everything that starts with the Mac that Furl can read: the user's agents, then /Library's.
    /// /System is never read.
    static func scan() -> [StartupItem] {
        let apps = installedApps()
        let appForBundleID: (String) -> AppRecord? = { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                  !url.path.contains("/.Trash/") else { return nil }
            return AppRecord(bundleID: id, name: appName(fromBundlePath: url.path), path: url.path)
        }
        let folders: [(URL, StartupItem.Domain)] = [
            (userAgentsFolder, .user),
            (URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), .systemAgent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), .systemDaemon),
        ]
        // Listing is quick; asking launchd is one process per item, so those run in parallel.
        var listed: [StartupItem] = []
        for (folder, domain) in folders {
            listed += items(in: folder, domain: domain, apps: apps, appForBundleID: appForBundleID, loadState: { _, _ in nil })
        }
        let targets = listed.map { ($0.label, $0.domain) }
        let states = ConcurrentResults<LoadState>(count: targets.count, initial: .off)
        DispatchQueue.concurrentPerform(iterations: targets.count) { i in
            if let label = targets[i].0 { states.set(i, loadState(label: label, domain: targets[i].1)) }
        }
        let values = states.values
        for i in listed.indices {
            listed[i].isLoaded = values[i].loaded
            listed[i].isRunning = values[i].running
        }
        return listed
    }

    // MARK: - launchd

    private static var guiDomain: String { "gui/\(getuid())" }

    private static func serviceTarget(label: String, domain: StartupItem.Domain) -> String {
        domain == .systemDaemon ? "system/\(label)" : "\(guiDomain)/\(label)"
    }

    /// `launchctl print`: exit 0 means loaded; "state = running" means it's running now.
    static func loadState(label: String, domain: StartupItem.Domain) -> LoadState {
        guard isUsableLabel(label) else { return .off }
        let out = ShellRunner.run(launchctl, arguments: ["print", serviceTarget(label: label, domain: domain)], timeout: 10)
        guard out.exitCode == 0 else { return .off }
        return LoadState(loaded: true, running: parseRunning(out.stdout))
    }

    static func parseRunning(_ printOutput: String) -> Bool {
        printOutput.split(separator: "\n").contains { line in
            line.trimmingCharacters(in: .whitespaces) == "state = running"
        }
    }

    enum TurnOffError: Error, Equatable {
        case notAllowed
        case changed
        case stillLoaded(String)
        case trash(String)

        var message: String {
            switch self {
            case .notAllowed: return "Furl only turns off items in your own LaunchAgents folder."
            case .changed: return "The file changed since Furl read it, so nothing was moved. Rescan and try again."
            case .stillLoaded(let detail): return "macOS didn’t stop it\(detail.isEmpty ? "" : " (\(detail))"), so nothing was moved."
            case .trash(let detail): return "It was stopped, but its file couldn’t go to the Trash: \(detail)"
            }
        }
    }

    /// True when `path` is a plist directly inside `~/Library/LaunchAgents`.
    static func isInUserAgentsFolder(_ path: String) -> Bool {
        let folder = userAgentsFolder.standardizedFileURL.path
        let url = URL(fileURLWithPath: path).standardizedFileURL
        return url.deletingLastPathComponent().path == folder && url.pathExtension.lowercased() == "plist"
    }

    /// Stops a user agent and moves its plist to the Trash. Re-reads the file first: it must still be
    /// the same regular file with the same label, outside Apple's namespace. Always the Trash, never
    /// a permanent delete, whatever the deletion mode.
    static func turnOff(_ item: StartupItem) -> Result<(trashed: TrashedItem, wasLoaded: Bool), TurnOffError> {
        guard item.canTurnOff, isInUserAgentsFolder(item.path), let label = item.label, !isAppleLabel(label),
              let stamp = item.stamp else { return .failure(.notAllowed) }
        guard stamp.matches(item.path, checkModified: true), let data = readPlistFile(at: item.path),
              let plist = parse(data), plist.label == label else { return .failure(.changed) }

        let wasLoaded = loadState(label: label, domain: .user).loaded
        if wasLoaded {
            let out = ShellRunner.run(launchctl, arguments: ["bootout", guiDomain, item.path], timeout: 20)
            if loadState(label: label, domain: .user).loaded {
                let detail = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(.stillLoaded(String(detail.prefix(160))))
            }
        }

        let result = DeletionService.deletePaths([item.path], mode: .moveToTrash, expected: [item.path: stamp])
        guard let trashed = result.trashedItems.first else {
            if wasLoaded {
                // Leave things as they were: the file stays, so start it again.
                _ = ShellRunner.run(launchctl, arguments: ["bootstrap", guiDomain, item.path], timeout: 20)
            }
            if !result.skippedPaths.isEmpty { return .failure(.changed) }
            return .failure(.trash(result.errors.first ?? "unknown error"))
        }
        return .success((trashed, wasLoaded))
    }

    /// After Undo put a plist back: starts it again if it was running when it was turned off. Checks
    /// the restored file the same way a scan does before handing it to launchd.
    @discardableResult
    static func startAgain(restoredPath path: String) -> Bool {
        guard isInUserAgentsFolder(path), CleanupStamp.read(path)?.kind == .file,
              let data = readPlistFile(at: path), let plist = parse(data), let label = plist.label,
              isUsableLabel(label), !isAppleLabel(label), !plist.disabled,
              !loadState(label: label, domain: .user).loaded else { return false }
        let out = ShellRunner.run(launchctl, arguments: ["bootstrap", guiDomain, path], timeout: 20)
        return out.exitCode == 0
    }
}
