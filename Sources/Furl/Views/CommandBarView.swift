import AppKit
import SwiftUI

/// CommandBar board: a 600 pt panel 96 pt from the top of the window over a scrim. Search row (52),
/// grouped list (rows 36, max 420), footer (34) with the keys and "Cleaning always asks first".
struct CommandBarOverlay: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: CommandBarStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    @State private var query = ""
    @State private var selectedID: String?
    @State private var keyMonitor: Any?
    @FocusState private var fieldFocused: Bool

    private var items: [CommandBarItem] {
        CommandBarCatalog.items(currentSection: state.selectedSection, isScanning: state.isScanningAny,
                                isCleaning: state.isCleaning, canUndo: state.lastUndo != nil)
    }

    private var groups: [CommandBarResultGroup] { CommandBarMatcher.results(query: query, items: items) }
    private var flat: [CommandBarItem] { groups.flatMap(\.items) }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(colorScheme == .dark ? 0.45 : 0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)

            panel
                .padding(.top, 96)
        }
        .onAppear {
            query = ""
            selectedID = flat.first?.id
            fieldFocused = true
            installKeyMonitor()
        }
        .onDisappear(perform: removeKeyMonitor)
        .onChange(of: query) {
            selectedID = flat.first?.id
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            searchRow
            Rectangle().fill(Theme.hairline).frame(height: 1)
            if groups.isEmpty {
                noMatches
            } else {
                list
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            footer
        }
        .frame(width: 600)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.18), radius: 24, y: 24)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Jump to")
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .accessibilityHidden(true)
            TextField("Jump to a section or action", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(Theme.ink)
                .focused($fieldFocused)
                .accessibilityLabel("Jump to a section or action")
                .accessibilityHint("Type to filter. Up and down arrows move, Return opens.")
            CommandBarKeycaps(keys: ["esc"])
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups, id: \.group) { group in
                        SectionLabel(text: group.group.rawValue)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.items) { item in
                            row(item).id(item.id)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selectedID) {
                guard let selectedID else { return }
                proxy.scrollTo(selectedID)
            }
        }
    }

    private func row(_ item: CommandBarItem) -> some View {
        let selected = item.id == selectedID
        return Button {
            run(item)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Theme.sweep : Theme.inkSecondary)
                    .frame(width: 18)
                Text(item.title)
                    .font(Theme.body)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if !item.shortcut.isEmpty {
                    CommandBarKeycaps(keys: item.shortcut)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.mintTint)
                }
            }
            .opacity(item.isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { selectedID = item.id } }
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityHint(item.spokenShortcut.map { "Shortcut: \($0)" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var noMatches: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .padding(.bottom, 4)
            Text("No matches")
                .font(Theme.bodyStrong)
                .foregroundStyle(Theme.ink)
            Text("Try a section name, like Duplicates.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 168)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            footerHint(["↑", "↓"], "Move")
            footerHint(["↩"], "Open")
            footerHint(["esc"], "Close")
            Spacer(minLength: 8)
            Text("Cleaning always asks first")
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Theme.surfaceSubtle)
        .accessibilityHidden(true)
    }

    private func footerHint(_ keys: [String], _ text: String) -> some View {
        HStack(spacing: 5) {
            CommandBarKeycaps(keys: keys)
            Text(text)
        }
    }

    // MARK: - Keys

    /// A local monitor, so arrows, Return and Esc work while the search field has focus.
    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let plain = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            let code = event.keyCode
            guard plain else { return event }
            let handled = MainActor.assumeIsolated { handleKey(code) }
            return handled ? nil : event
        }
    }

    /// True when the key was used (and so swallowed).
    private func handleKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case 125: move(1)                      // ↓
        case 126: move(-1)                     // ↑
        case 36, 76:                           // Return, keypad Enter
            if let item = flat.first(where: { $0.id == selectedID }) { run(item) }
        case 53: close()                       // Esc
        default: return false
        }
        return true
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func move(_ delta: Int) {
        let list = flat
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selectedID } ?? -delta
        let next = (current + delta + list.count) % list.count
        selectedID = list[next].id
        // The field keeps VoiceOver focus; say which row is now highlighted.
        let item = list[next]
        let spoken = [item.accessibilityLabel, item.spokenShortcut].compactMap { $0 }.joined(separator: ", ")
        NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested,
                             userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func close() {
        store.isPresented = false
    }

    private func run(_ item: CommandBarItem) {
        guard item.isEnabled else { return }
        close()
        // After the panel is gone, so an alert or sheet the action opens takes focus cleanly.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { CommandBarRunner.run(item.action, state: state, openWindow: openWindow) }
        }
    }
}

/// Does what an item says. Anything that removes files goes through its usual confirm.
@MainActor
enum CommandBarRunner {
    static func run(_ action: CommandBarAction, state: AppState, openWindow: OpenWindowAction) {
        switch action {
        case .section(let section):
            state.selectedSection = section
        case .devTools:
            state.openDevToolsFilter = true
            state.selectedSection = .apps
        case .scanAll:
            Task { await state.scanAll() }
        case .rescanSection:
            Task { await FurlApp.rescanCurrentSection(state) }
        case .cleanSafe:
            Task { await AppServices.confirmAndCleanSafe(trigger: .commandBar) }
        case .undoLastCleanup:
            Task { await state.undoLastCleanup() }
        case .emptyFurlTrash:
            // The Overview owns the Trash confirm (TrashEmpty board); it opens it on arrival.
            CommandBarStore.shared.pendingEmptyFurlTrash = true
            state.selectedSection = .dashboard
        case .find:
            InspectorStore.shared.requestFind(state: state)
        case .addScanFolder:
            state.addExtraScanRoot()
        case .checkForUpdates:
            UpdateChecker.openAboutAndCheck(openWindow: openWindow)
        case .reportProblem:
            ReportProblemStore.shared.present()
        case .settings(let tab):
            SettingsTab.select(tab)
            AppWindows.showSettings()
        }
    }
}

/// Small keycaps for shortcuts: 20 pt tall, surfaceSubtle fill, border stroke, 11 pt medium.
struct CommandBarKeycaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1))
            }
        }
    }
}
