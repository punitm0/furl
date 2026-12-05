import Foundation

/// The Security screen's results. Checks run when the screen opens and on Check Again, never in the
/// background.
@MainActor
final class SecurityStore: ObservableObject {
    static let shared = SecurityStore()

    @Published private(set) var checks: [SecurityCheck] = []
    @Published private(set) var isChecking = false

    private var task: Task<Void, Never>?

    func refresh() async {
        if let task {
            await task.value
            return
        }
        isChecking = true
        let run = Task { [weak self] in
            let results = await SecurityChecker.checkAll()
            self?.checks = results
        }
        task = run
        await run.value
        task = nil
        isChecking = false
    }

    var attentionCount: Int { checks.filter(\.needsAttention).count }
    var unknownCount: Int { checks.filter { $0.state == .unknown }.count }
}
