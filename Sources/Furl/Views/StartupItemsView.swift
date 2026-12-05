import AppKit
import SwiftUI

/// "Startup Items" (StartupItems board): everything that starts with the Mac, the app it belongs to,
/// and Turn Off for items left in ~/Library/LaunchAgents.
struct StartupItemsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: StartupItemsStore

    /// Check first rows (and Turn Off All) ask before acting; Safe rows act at once.
    @State private var confirm: [StartupItem]?

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Startup Items", subtitle: "Everything that starts with your Mac, and the app it belongs to.") {
                HeaderSearchField(text: $store.search, prompt: "Search startup items", width: 240)
            }
            toolbar
            content
        }
        .cleanSlateScreen()
        .task { if !store.hasLoaded { await store.refresh() } }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { targets in
            Button(targets.count == 1 ? "Turn Off" : "Turn Off \(targets.count)") {
                Task { await store.turnOff(targets, state: state) }
                confirm = nil
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: { targets in
            Text(confirmMessage(targets))
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            DiskSegmented(options: [StartupItemsStore.Filter.all, .removedApps], selection: $store.filter, title: { filter in
                filter == .all ? "All · \(store.allCount)" : "From removed apps · \(store.orphanCount)"
            }, height: 26)
            .fixedSize()
            Spacer(minLength: 8)
            Button {
                store.openLoginItems()
            } label: {
                HStack(spacing: 6) {
                    Text("Login Items")
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(SweepButtonStyle(kind: .secondary, height: 30))
            .help("Open System Settings › General › Login Items")
            Button("Rescan") { Task { await store.refresh() } }
                .buttonStyle(SweepButtonStyle(kind: .secondary, height: 30))
                .disabled(store.isLoading)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if !store.hasLoaded {
            loading
        } else if store.items.isEmpty {
            empty
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    legend
                    let removed = store.removedApps, yours = store.yours, everyone = store.everyone
                    if removed.isEmpty && yours.isEmpty && everyone.isEmpty {
                        Text(store.search.isEmpty ? "No startup items from removed apps." : "No startup items match “\(store.search)”.")
                            .font(Theme.body)
                            .foregroundStyle(Theme.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                    if !removed.isEmpty {
                        group("From apps you removed", items: removed) {
                            Button("Turn Off All \(removed.count)") { confirm = removed }
                                .buttonStyle(SweepLinkStyle())
                                .disabled(!store.turningOff.isEmpty)
                        }
                    }
                    if !yours.isEmpty { group("From apps you have", items: yours) { EmptyView() } }
                    if !everyone.isEmpty {
                        group("For everyone on this Mac", items: everyone,
                              note: "In /Library. Changing these needs an administrator, so Furl only shows them.") { EmptyView() }
                    }
                    loginItemsCard
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, 16)
            }
        }
    }

    /// StartupItems board legend: the two chips with this screen's meanings.
    private var legend: some View {
        HStack(spacing: 18) {
            legendEntry(.safe, "its app is gone, so nothing needs it.")
            legendEntry(.checkFirst, "its app is still here and may need it.")
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What the labels mean")
    }

    private func legendEntry(_ tier: RiskTier, _ meaning: String) -> some View {
        HStack(spacing: 6) {
            RiskChip(tier: tier, compact: true, help: "\(tier.label): \(meaning)")
            Text(meaning).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tier.label): \(meaning)")
    }

    private func group<Action: View>(_ title: String, items: [StartupItem], note: String? = nil,
                                     @ViewBuilder action: () -> Action) -> some View {
        let action = action()
        return GroupCard {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    SectionLabel(text: title)
                    Text("\(items.count)")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 8)
                    action
                }
                if let note {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
        } content: {
            ForEach(items) { item in
                GroupRow { row(item) }
            }
        }
    }

    // MARK: Row

    private func row(_ item: StartupItem) -> some View {
        HStack(spacing: 12) {
            ownerIcon(item)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if item.domain.isSystem {
                        smallChip(item.domain == .systemDaemon ? "Daemon" : "Agent")
                    }
                    if let tier = item.tier { RiskChip(tier: tier) }
                }
                Text(item.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WhyButton(explanation: why(item), action: WhyAction(title: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            })
            runState(item)
            Text(item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .frame(width: 84, alignment: .trailing)
                .help("Last changed")
            actionCell(item)
                .frame(width: 104, alignment: .trailing)
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
        }
    }

    @ViewBuilder private func ownerIcon(_ item: StartupItem) -> some View {
        switch item.owner {
        case .app(_, let bundlePath):
            AppIconView(bundlePath: bundlePath, size: 28)
                .accessibilityHidden(true)
        case .program:
            Image(systemName: "terminal")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 28, height: 28)
                .background(Theme.border, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
        case .missing, .unknown:
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Theme.controlBorder, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.4]))
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
        }
    }

    private func smallChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Theme.border, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize()
    }

    private func runState(_ item: StartupItem) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(item.isRunning ? Theme.success : Theme.inkTertiary)
                .frame(width: 7, height: 7)
            Text(item.isRunning ? "Running" : "Not running")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
        .frame(width: 92, alignment: .leading)
        .help(item.isRunning ? "Running now" : (item.isLoaded ? "Loaded, waiting to run" : "Not loaded"))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func actionCell(_ item: StartupItem) -> some View {
        if store.turningOff.contains(item.id) {
            ProgressView().controlSize(.small)
        } else if item.canTurnOff {
            Button("Turn Off") {
                if item.tier == .safe {
                    Task { await store.turnOff([item], state: state) }
                } else {
                    confirm = [item]
                }
            }
            .buttonStyle(SweepButtonStyle(kind: .secondary, height: 26))
            .fixedSize()
        } else if let reason = item.readOnly {
            HStack(spacing: 5) {
                Image(systemName: "lock")
                    .font(.system(size: 10, weight: .semibold))
                Text(reason.short)
                    .lineLimit(1)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.inkSecondary)
            .fixedSize()
            .help(reason.explanation)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Why?

    private func why(_ item: StartupItem) -> WhyExplanation {
        var lines: [WhyExplanation.Line] = []
        if let label = item.label { lines.append(.init(mark: .info, label: "Label", text: label)) }
        if let program = item.program {
            let missing = item.isOrphan ? " (missing)" : ""
            lines.append(.init(mark: .info, label: "Runs", text: program + missing))
        }
        switch item.owner {
        case .app(let name, let path):
            lines.append(.init(mark: .bad, label: "Belongs to", text: "\(name), still installed at \(path)"))
        case .program(let path):
            lines.append(.init(mark: .bad, label: "Belongs to", text: "No app, but its program is still on disk at \(path)"))
        case .missing(let appName):
            let text = appName.map { "\($0), which isn’t installed. No installed app has its ID or runs this program." }
                ?? "No installed app has its ID or runs this program."
            lines.append(.init(mark: .good, label: "Belongs to", text: text))
        case .unknown:
            if item.readOnly == nil {
                lines.append(.init(mark: .bad, label: "Belongs to", text: "Furl couldn’t tell which app uses it."))
            }
        }
        if let starts = startsText(item) { lines.append(.init(mark: .time, label: "Starts", text: starts)) }
        if let modified = item.modified {
            lines.append(.init(mark: .time, label: "Changed", text: modified.formatted(date: .abbreviated, time: .omitted)))
        }
        if let reason = item.readOnly {
            lines.append(.init(mark: .bad, label: "Read-only", text: reason.explanation))
        } else if item.canTurnOff {
            lines.append(.init(mark: .info, label: "Turn Off", text: "stops it and moves \(item.fileName) to the Trash. Undo it in History."))
        }
        let title: String
        switch item.tier {
        case .safe?: title = item.canTurnOff ? "Why is this Safe?" : "Why is this Safe? (needs an administrator)"
        case .checkFirst?: title = "Why check first?"
        default: title = "Why can’t Furl turn this off?"
        }
        return WhyExplanation(title: title, tier: item.tier, lines: lines)
    }

    private func startsText(_ item: StartupItem) -> String? {
        var parts: [String] = []
        if item.runAtLoad { parts.append(item.domain == .systemDaemon ? "When the Mac starts" : "At login") }
        if let interval = item.startInterval { parts.append("every \(Self.interval(interval))") }
        if item.keepAlive { parts.append("restarts if it quits") }
        if item.disabled { parts.append("turned off in its file") }
        guard !parts.isEmpty else { return nil }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func interval(_ seconds: Int) -> String {
        if seconds % 3600 == 0 { let h = seconds / 3600; return h == 1 ? "hour" : "\(h) hours" }
        if seconds % 60 == 0 { let m = seconds / 60; return m == 1 ? "minute" : "\(m) minutes" }
        return "\(seconds) seconds"
    }

    // MARK: Confirm

    private var confirmTitle: String {
        guard let targets = confirm else { return "" }
        if targets.count == 1, let item = targets.first {
            if case .app(let name, _) = item.owner { return "Turn off \(name)’s startup item?" }
            return "Turn off \(item.displayName)?"
        }
        return "Turn off \(targets.count) startup items?"
    }

    private func confirmMessage(_ targets: [StartupItem]) -> String {
        if targets.count == 1, let item = targets.first, item.tier == .checkFirst {
            let label = item.label ?? item.fileName
            let owner: String
            switch item.owner {
            case .app(let name, _): owner = "\(name) is still installed, and may need it. "
            case .program: owner = "Its program is still on disk, and may need it. "
            default: owner = ""
            }
            let comesBack = if case .app(let name, _) = item.owner { " \(name) may add it back next time it opens." } else { "" }
            return "\(owner)Furl stops \(label) now and moves its file to the Trash.\(comesBack) You can undo this in History."
        }
        return "Their apps aren’t installed. Furl stops them and moves their files to the Trash. You can undo this in History."
    }

    // MARK: Loading, empty, Login Items

    private var loading: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading startup items…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.ink)
                Text("~/Library/LaunchAgents")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.inkSecondary)
            }
            GroupCard {
                Color.clear.frame(height: 0)
            } content: {
                ForEach(0..<4, id: \.self) { _ in
                    GroupRow {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 7).fill(Theme.border).frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 6) {
                                Capsule().fill(Theme.border).frame(width: 180, height: 9)
                                Capsule().fill(Theme.border).frame(width: 320, height: 8)
                            }
                        }
                    }
                }
            }
            .accessibilityHidden(true)
            Text("Takes a second or two. Furl reads the files and asks macOS which ones are running.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "power")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.sweep)
                .frame(width: 44, height: 44)
                .background(Theme.mintTint, in: Circle())
                .accessibilityHidden(true)
            Text("Nothing extra starts with your Mac")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text("No app has added its own startup items. Apps you allowed in System Settings can still start at login.")
                .font(.system(size: 12.5))
                .lineSpacing(3)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
            loginItemsButton
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loginItemsCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 28, height: 28)
                .background(Theme.border, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Login items and background apps")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("Apps you allowed in System Settings also start with your Mac. macOS keeps that list to itself, so turn those on or off there.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            loginItemsButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }

    private var loginItemsButton: some View {
        Button {
            store.openLoginItems()
        } label: {
            HStack(spacing: 6) {
                Text("Open Login Items")
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(SweepButtonStyle(kind: .secondary, height: 26))
        .fixedSize()
    }
}
