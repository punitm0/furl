import Foundation

/// Drives the "System Data, explained" sheet. Each slow part loads on its own so fast parts show
/// at once (SystemData board: Loading state).
@MainActor
final class SystemDataModel: ObservableObject {
    enum Load<Value: Equatable>: Equatable {
        case loading
        case loaded(Value)
        case failed
    }

    @Published private(set) var snapshots: Load<SystemDataService.LocalSnapshots> = .loading
    @Published private(set) var volumes: Load<SystemDataService.SystemVolumes> = .loading
    @Published private(set) var swapUsed: Int64?
    @Published private(set) var appData: Load<SystemDataService.AppDataSummary> = .loading
    @Published private(set) var isThinning = false
    @Published var thinMessage: String?

    private var started = false

    func start() {
        guard !started else { return }
        started = true
        Task { await reloadSnapshots() }
        Task {
            let result = await Task.detached(priority: .utility) {
                (SystemDataService.systemVolumes(), SystemDataService.swapUsedBytes())
            }.value
            volumes = result.0.map { .loaded($0) } ?? .failed
            swapUsed = result.1
        }
        Task {
            let summary = await Task.detached(priority: .utility) { SystemDataService.applicationSupport() }.value
            appData = .loaded(summary)
        }
    }

    private func reloadSnapshots() async {
        let result = await Task.detached(priority: .utility) { SystemDataService.localSnapshots() }.value
        snapshots = result.map { .loaded($0) } ?? .failed
    }

    /// Thins snapshots; the service re-lists them right before acting.
    func thinSnapshots(purgeBytes: Int64) async {
        guard !isThinning else { return }
        isThinning = true
        let result = await Task.detached(priority: .userInitiated) {
            SystemDataService.thinLocalSnapshots(purgeBytes: purgeBytes)
        }.value
        isThinning = false
        switch result {
        case .nothingToThin:
            thinMessage = "There were no snapshots left to thin."
        case .thinned(let before, let after):
            let removed = max(0, before - after)
            thinMessage = removed == 0
                ? "macOS kept all \(before) snapshots for now. It thins them by itself when space runs low."
                : "Removed \(removed) of \(before) snapshots."
        case .failed(let reason):
            thinMessage = reason
        }
        await reloadSnapshots()
    }
}
