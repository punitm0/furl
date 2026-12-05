import Foundation

/// The ⌘K command bar (CommandBar board): jump to a section or run a common action.
/// Nothing in here deletes: actions that remove files only open their usual confirm.
@MainActor
final class CommandBarStore: ObservableObject {
    static let shared = CommandBarStore()

    @Published var isPresented = false
    /// One-shot hand-off: the Overview owns the Trash confirm, so it opens it when this is set.
    @Published var pendingEmptyFurlTrash = false

    func toggle() { isPresented.toggle() }
}

enum CommandBarGroup: String, CaseIterable, Sendable {
    case sections = "Sections"
    case actions = "Actions"
    case settings = "Settings"
}

enum CommandBarAction: Equatable, Sendable {
    case section(SidebarSection)
    case devTools
    case scanAll
    case rescanSection
    case cleanSafe
    case undoLastCleanup
    case emptyFurlTrash
    case find
    case addScanFolder
    case checkForUpdates
    case reportProblem
    case settings(SettingsTab)
}

struct CommandBarItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    var subtitle: String?
    let group: CommandBarGroup
    var keywords: [String] = []
    /// Keycaps, e.g. ["⌘", "1"]; empty when the item has no shortcut of its own.
    var shortcut: [String] = []
    let systemImage: String
    let action: CommandBarAction
    var isEnabled = true

    /// What VoiceOver reads for the row.
    var accessibilityLabel: String {
        var parts = [title.replacingOccurrences(of: "…", with: "")]
        if let subtitle { parts.append(subtitle) }
        if !isEnabled { parts.append("Unavailable") }
        return parts.joined(separator: ", ")
    }

    var spokenShortcut: String? {
        guard !shortcut.isEmpty else { return nil }
        let names = ["⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌃": "Control"]
        return shortcut.map { names[$0] ?? $0 }.joined(separator: " ")
    }
}

struct CommandBarResultGroup: Equatable, Sendable {
    let group: CommandBarGroup
    let items: [CommandBarItem]
}

// MARK: - Catalog

enum CommandBarCatalog {
    /// A few plain words per section. A new section without an entry still shows by its title.
    static let sectionKeywords: [SidebarSection: [String]] = [
        .dashboard: ["home", "summary", "safe", "start"],
        .smartReview: ["suggestions", "review", "ai", "junk"],
        .junk: ["cache", "caches", "logs", "temp", "junk", "browser", "xcode", "deriveddata", "clean"],
        .worktrees: ["git", "worktree", "branch", "repo", "merged"],
        .duplicates: ["dupes", "copies", "same", "identical"],
        .largeFiles: ["big", "large", "huge", "video", "files"],
        .apps: ["app", "uninstall", "uninstaller", "remove", "leftovers"],
        .compress: ["zip", "shrink", "images", "photos", "heic", "video"],
        .processes: ["memory", "ram", "ports", "servers", "dev server", "node", "kill", "sessions"],
        .disk: ["space", "map", "storage", "what grew", "snapshots", "usage"],
        .activity: ["history", "undo", "trash", "restore", "log"],
        .find: ["search", "files", "lookup"],
        .cloud: ["icloud", "drive", "dropbox", "online-only", "offload", "cloud"],
        .startupItems: ["login", "launch", "agents", "startup", "boot", "login items"],
        .security: ["filevault", "firewall", "gatekeeper", "sip", "protection", "xprotect"],
    ]

    static let devToolsKeywords = [
        "node_modules", "npm", "node", "homebrew", "brew", "pip", "python", "ruby", "gem", "rust", "cargo",
        "nvm", "pyenv", "rbenv", "sdk", "dev tools", "developer", "global packages", "language versions",
    ]

    static func items(currentSection: SidebarSection, isScanning: Bool, isCleaning: Bool,
                      canUndo: Bool) -> [CommandBarItem] {
        var items: [CommandBarItem] = []
        // ⌘1…⌘9 match FurlApp's menu: the first nine sections in enum order.
        for (index, section) in SidebarSection.allCases.enumerated() {
            items.append(CommandBarItem(
                id: "section.\(section.id)",
                title: section.rawValue,
                subtitle: section.group == .overview ? nil : section.group.rawValue,
                group: .sections,
                keywords: sectionKeywords[section] ?? [],
                shortcut: index < 9 ? ["⌘", "\(index + 1)"] : [],
                systemImage: section.systemImage,
                action: .section(section)))
        }
        // A tab inside Apps & Leftovers, not a section: listed after the real sections so the ⌘1…⌘9 run
        // stays unbroken.
        items.append(CommandBarItem(
            id: "devTools", title: "Developer tools", subtitle: "In \(SidebarSection.apps.rawValue)",
            group: .sections, keywords: devToolsKeywords, systemImage: "wrench.and.screwdriver",
            action: .devTools))

        items += [
            CommandBarItem(id: "scanAll", title: "Scan Everything", subtitle: isScanning ? "Already scanning" : nil,
                           group: .actions, keywords: ["scan", "refresh", "check"], shortcut: ["⌘", "R"],
                           systemImage: "arrow.clockwise", action: .scanAll, isEnabled: !isScanning),
            CommandBarItem(id: "rescan", title: "Rescan This Section", subtitle: currentSection.rawValue,
                           group: .actions, keywords: ["scan", "refresh", "reload"], shortcut: ["⇧", "⌘", "R"],
                           systemImage: "arrow.triangle.2.circlepath", action: .rescanSection, isEnabled: !isScanning),
            CommandBarItem(id: "cleanSafe", title: "Clean Safe Items…", subtitle: "Asks before anything moves",
                           group: .actions, keywords: ["clean", "cache", "junk", "free", "safe", "trash", "sweep"],
                           systemImage: "trash", action: .cleanSafe, isEnabled: !isCleaning),
        ]
        if canUndo {
            items.append(CommandBarItem(
                id: "undo", title: "Undo Last Cleanup", group: .actions, keywords: ["restore", "put back", "undo"],
                shortcut: ["⌥", "⌘", "Z"], systemImage: "arrow.uturn.backward", action: .undoLastCleanup,
                isEnabled: !isCleaning))
        }
        items += [
            CommandBarItem(id: "emptyFurlTrash", title: "Empty Furl’s Items from the Trash…", subtitle: "Asks first",
                           group: .actions, keywords: ["trash", "empty", "bin", "delete"],
                           systemImage: "trash.slash", action: .emptyFurlTrash, isEnabled: !isCleaning),
            CommandBarItem(id: "find", title: "Find in Scan Results", group: .actions,
                           keywords: ["search", "find", "lookup"], shortcut: ["⌘", "F"],
                           systemImage: "magnifyingglass", action: .find),
            CommandBarItem(id: "addFolder", title: "Also Scan a Folder…", group: .actions,
                           keywords: ["folder", "add", "drive", "external", "volume"], shortcut: ["⌘", "O"],
                           systemImage: "folder.badge.plus", action: .addScanFolder),
            CommandBarItem(id: "updates", title: "Check for Updates…", group: .actions,
                           keywords: ["update", "version", "upgrade", "new"],
                           systemImage: "arrow.down.circle", action: .checkForUpdates),
            CommandBarItem(id: "report", title: "Report a Problem…", group: .actions,
                           keywords: ["bug", "issue", "feedback", "help", "crash"],
                           systemImage: "exclamationmark.bubble", action: .reportProblem),
        ]

        items += [
            CommandBarItem(id: "settings.general", title: "Settings", subtitle: "General", group: .settings,
                           keywords: ["preferences", "general", "appearance", "theme", "menu bar", "login", "settings"],
                           shortcut: ["⌘", ","], systemImage: "gearshape", action: .settings(.general)),
            CommandBarItem(id: "settings.automation", title: "Automation", subtitle: "Settings", group: .settings,
                           keywords: ["auto-sweep", "auto sweep", "schedule", "automatic", "preferences", "settings"],
                           systemImage: "clock.arrow.2.circlepath", action: .settings(.automation)),
            CommandBarItem(id: "settings.folders", title: "Scanning", subtitle: "Settings", group: .settings,
                           keywords: ["folders", "scan folders", "ignore", "exclude", "preferences", "settings"],
                           systemImage: "folder", action: .settings(.folders)),
            CommandBarItem(id: "settings.permissions", title: "Permissions", subtitle: "Settings", group: .settings,
                           keywords: ["full disk access", "privacy", "access", "preferences", "settings"],
                           systemImage: "lock.shield", action: .settings(.permissions)),
        ]
        return items
    }
}

// MARK: - Matching

/// Fuzzy matching and ranking for the bar. Title matches beat keyword matches; letters typed in
/// order still match ("lrg" → Large Files).
enum CommandBarMatcher {
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'")
    }

    private static func words(_ text: String) -> [Substring] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    /// Score for one query word against one item, or nil when it doesn't match.
    static func score(token: String, title: String, keywords: [String]) -> Int? {
        let token = normalize(token)
        guard !token.isEmpty else { return 0 }
        let title = normalize(title)
        if title == token { return 1000 }
        if title.hasPrefix(token) { return 900 }
        if words(title).contains(where: { $0.hasPrefix(token) }) { return 800 }
        if token.count >= 2, title.contains(token) { return 700 }

        var best: Int?
        for keyword in keywords.map(normalize) {
            let s: Int?
            if keyword == token { s = 650 }
            else if keyword.hasPrefix(token) { s = 600 }
            else if words(keyword).contains(where: { $0.hasPrefix(token) }) { s = 550 }
            else { s = nil }
            if let s { best = max(best ?? s, s) }
        }
        if let best { return best }

        guard token.count >= 2 else { return nil }
        if let fuzzy = subsequenceScore(token, in: title) { return 300 + fuzzy }
        let keywordFuzzy = keywords.compactMap { subsequenceScore(token, in: normalize($0)) }.max()
        return keywordFuzzy.map { 100 + $0 }
    }

    /// 0…199 for letters found in order: rewards runs and word starts, costs gaps.
    static func subsequenceScore(_ token: String, in text: String) -> Int? {
        let needle = Array(token), hay = Array(text)
        guard !needle.isEmpty else { return nil }
        var score = 100, i = 0, last = -1
        for (index, char) in hay.enumerated() where i < needle.count && char == needle[i] {
            let wordStart = index == 0 || !(hay[index - 1].isLetter || hay[index - 1].isNumber)
            if wordStart { score += 8 }
            if last >= 0 {
                if index == last + 1 { score += 5 } else { score -= min(index - last - 1, 10) }
            }
            last = index
            i += 1
        }
        guard i == needle.count else { return nil }
        return max(0, min(score, 199))
    }

    /// Score for a whole query: every word must match; nil when one doesn't.
    static func score(query: String, item: CommandBarItem) -> Int? {
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return 0 }
        var total = 0
        for token in tokens {
            guard let s = score(token: token, title: item.title, keywords: item.keywords) else { return nil }
            total += s
        }
        return total
    }

    /// Grouped results. Empty query: everything in catalog order. Otherwise matches only, best first,
    /// with the group holding the best match first.
    static func results(query: String, items: [CommandBarItem]) -> [CommandBarResultGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return CommandBarGroup.allCases.compactMap { group in
                let inGroup = items.filter { $0.group == group }
                return inGroup.isEmpty ? nil : CommandBarResultGroup(group: group, items: inGroup)
            }
        }
        let scored = items.enumerated().compactMap { index, item -> (item: CommandBarItem, score: Int, index: Int)? in
            score(query: trimmed, item: item).map { (item, $0, index) }
        }
        let groups = CommandBarGroup.allCases.enumerated().compactMap { order, group
            -> (group: CommandBarResultGroup, best: Int, order: Int)? in
            let matches = scored.filter { $0.item.group == group }
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            guard let best = matches.first?.score else { return nil }
            return (CommandBarResultGroup(group: group, items: matches.map(\.item)), best, order)
        }
        return groups.sorted { $0.best != $1.best ? $0.best > $1.best : $0.order < $1.order }.map(\.group)
    }
}
