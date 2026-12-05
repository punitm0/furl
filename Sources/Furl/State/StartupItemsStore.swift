import AppKit
import Foundation

/// Startup Items (StartupItems board): what starts with the Mac, and Turn Off for the user's own agents.
@MainActor
final class StartupItemsStore: ObservableObject {
    static let shared = StartupItemsStore()

    enum Filter: Hashable { case all, removedApps }

    @Published private(set) var items: [StartupItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var turningOff: Set<String> = []
    @Published var filter: Filter = .all
    @Published var search = ""

    private init() {}

    // MARK: Groups (board order)

    private var visible: [StartupItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return items.filter { item in
            (filter == .all || item.isOrphan)
                && (query.isEmpty || item.displayName.localizedCaseInsensitiveContains(query)
                    || item.detail.localizedCaseInsensitiveContains(query))
        }
    }

    /// "From apps you removed": the user's own orphans, each one Turn Off away.
    var removedApps: [StartupItem] { visible.filter { $0.domain == .user && $0.isOrphan && $0.canTurnOff } }
    /// "From apps you have": the rest of `~/Library/LaunchAgents`, read-only ones included.
    var yours: [StartupItem] { visible.filter { $0.domain == .user && !($0.isOrphan && $0.canTurnOff) } }
    /// "For everyone on this Mac": /Library, shown only.
    var everyone: [StartupItem] { visible.filter { $0.domain.isSystem } }

    var allCount: Int { items.count }
    var orphanCount: Int { items.filter(\.isOrphan).count }
    /// The sidebar badge: orphans the user can turn off.
    var actionableCount: Int { items.filter { $0.isOrphan && $0.canTurnOff }.count }

    // MARK: Loading

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        let found = await Task.detached(priority: .userInitiated) { StartupItemsService.scan() }.value
        items = found.sorted { lhs, rhs in
            lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
        isLoading = false
        hasLoaded = true
    }

    // MARK: Turn Off

    /// Stops each item and moves its file to the Trash, one by one, then records one History entry
    /// whose Undo puts the files back and starts the ones that were running.
    func turnOff(_ targets: [StartupItem], state: AppState) async {
        let targets = targets.filter { $0.canTurnOff && !turningOff.contains($0.id) }
        guard !targets.isEmpty else { return }
        turningOff.formUnion(targets.map(\.id))
        defer { turningOff.subtract(targets.map(\.id)) }

        let outcome = await Task.detached(priority: .userInitiated) { () -> ([TrashedItem], [String], [String], [String]) in
            var trashed: [TrashedItem] = []
            var wasLoaded: [String] = []
            var names: [String] = []
            var errors: [String] = []
            for item in targets {
                switch StartupItemsService.turnOff(item) {
                case .success(let done):
                    trashed.append(done.trashed)
                    names.append(item.displayName)
                    if done.wasLoaded { wasLoaded.append(item.path) }
                case .failure(let error):
                    errors.append("Couldn’t turn off \(item.label ?? item.fileName). \(error.message)")
                }
            }
            return (trashed, wasLoaded, names, errors)
        }.value
        let (trashed, wasLoaded, names, errors) = outcome

        let turnedOff = Set(trashed.map(\.originalPath))
        items.removeAll { turnedOff.contains($0.path) }

        if !trashed.isEmpty {
            let entryID = ActivityLog.shared.recordStartupTurnOff(trashed: trashed, names: names, startAgain: wasLoaded)
            let what = names.count == 1 ? names[0] : "\(names.count) startup items"
            state.statusBanner = names.count == 1
                ? "Turned off \(what). Its file is in the Trash."
                : "Turned off \(what). Their files are in the Trash."
            state.bannerUndo = BannerUndo(help: "Put the file back and start it again") {
                guard let entry = ActivityLog.shared.entries.first(where: { $0.id == entryID }) else { return }
                Task { await ActivityLog.shared.undo(entry, state: state, compress: AppServices.compress) }
            }
        }
        if !errors.isEmpty { state.errorBanner = errors.joined(separator: "\n") }
    }

    func openLoginItems() {
        NSWorkspace.shared.open(StartupItemsService.loginItemsURL)
    }
}
