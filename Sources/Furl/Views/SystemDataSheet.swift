import SwiftUI

/// SystemData board: the "System Data, explained" sheet, opened from the macOS & system explainer.
/// 720 wide, padding 22/24/20, gap 14. Rows: 30 pt icon tile, title + chip, one sentence, size on the
/// right with an optional note and action. Only snapshots act here; the rest links to its screen.
struct SystemDataSheet: View {
    @ObservedObject var state: AppState
    let snapshot: VolumeSnapshot
    let onClose: () -> Void

    @StateObject private var model = SystemDataModel()
    @ObservedObject private var fullDiskAccess = FullDiskAccess.shared
    @Environment(\.openSettings) private var openSettings
    @State private var showFolders = false
    @State private var confirmThin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summary
                    SystemDataLegend()
                    if !fullDiskAccess.isGranted { accessLine }
                    VStack(alignment: .leading, spacing: 0) {
                        snapshotsRow
                        purgeableRow
                        swapRow
                        cachesRow
                        appDataRow
                        macOSRow
                    }
                }
                // Keeps the size column clear of the scroller; the negative margin below keeps the 24 pt edge.
                .padding(.trailing, 14)
            }
            .padding(.trailing, -14)
            .scrollIndicators(.automatic)
            footer
        }
        .padding(EdgeInsets(top: 22, leading: 24, bottom: 20, trailing: 24))
        .frame(width: 720)
        .frame(minHeight: 420, idealHeight: 760, maxHeight: 820)
        .background(Theme.surface)
        .onAppear { model.start() }
        .alert("Thin local snapshots?", isPresented: $confirmThin) {
            Button("Thin Snapshots") {
                Task { await model.thinSnapshots(purgeBytes: snapshot.purgeableBytes) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS picks which local snapshots to remove. Your backups on the Time Machine disk aren't touched. This can't be undone.")
        }
    }

    // MARK: Header, summary, footer

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("System Data, explained")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("What macOS counts as System Data, in plain words. Sizes with ≈ are estimates.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.inkSecondary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close")
            .accessibilityLabel("Close")
        }
    }

    private struct Part: Identifiable {
        let id: String
        let bytes: Int64
        let color: Color
    }

    /// The measured parts, in bar order. Snapshots sit inside purgeable, so they aren't added.
    private var parts: [Part] {
        var list: [Part] = [Part(id: "purgeable", bytes: snapshot.purgeableBytes, color: Theme.mint)]
        if case .loaded(let v) = model.volumes { list.append(Part(id: "vm", bytes: v.vmBytes, color: Theme.memory)) }
        if state.hasScannedJunk { list.append(Part(id: "caches", bytes: state.totalJunkReclaimableBytes, color: Theme.sweep)) }
        if case .loaded(let a) = model.appData { list.append(Part(id: "appData", bytes: a.totalBytes, color: Theme.warning)) }
        if case .loaded(let v) = model.volumes { list.append(Part(id: "macOS", bytes: v.macOSBytes, color: Theme.storageSystem)) }
        return list.filter { $0.bytes > 0 }
    }

    private var isMeasuring: Bool {
        model.volumes == .loading || model.appData == .loading || model.snapshots == .loading
    }

    private var summary: some View {
        let parts = self.parts
        let total = parts.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(total > 0 ? "≈ " + FileSizeHelper.formatBytes(total) : "—")
                    .font(Theme.display(24))
                    .foregroundStyle(total > 0 ? Theme.ink : Theme.inkSecondary)
                    .monospacedDigit()
                Text(isMeasuring ? "Measuring. This takes a few seconds." : "across the parts Furl can see")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.inkSecondary)
            }
            if total > 0 {
                GeometryReader { geo in
                    let gaps = CGFloat(max(parts.count - 1, 0)) * 2
                    let width = max(0, geo.size.width - gaps)
                    HStack(spacing: 2) {
                        ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                            UnevenRoundedRectangle(
                                topLeadingRadius: index == 0 ? 5 : 0,
                                bottomLeadingRadius: index == 0 ? 5 : 0,
                                bottomTrailingRadius: index == parts.count - 1 ? 5 : 0,
                                topTrailingRadius: index == parts.count - 1 ? 5 : 0,
                                style: .continuous
                            )
                            .fill(part.color)
                            .frame(width: max(3, width * CGFloat(part.bytes) / CGFloat(total)))
                        }
                    }
                }
                .frame(height: 12)
                .animation(.easeInOut(duration: 0.4), value: parts.map(\.bytes))
                .accessibilityHidden(true)
            }
        }
    }

    /// SystemData board: calm mint line, lock icon, Open Settings. No ✕: it goes away once access is on.
    private var accessLine: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock")
                .font(.system(size: 13, weight: .medium))
            Text("Some app folders need Full Disk Access to measure, so App data reads low.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") {
                SettingsTab.select(.permissions)
                AppWindows.activateForWindow()
                openSettings()
            }
            .buttonStyle(SweepButtonStyle(kind: .secondary, height: 26))
            .fixedSize()
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Theme.sweepDeep)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.mintTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fullDiskAccess.refresh()
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(footerNote)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Done", action: onClose)
                .buttonStyle(SweepButtonStyle(kind: .primary, height: 30))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.top, 4)
    }

    private var footerNote: String {
        if case .loaded(let a) = model.appData, a.unreadableCount > 0 { return "Sizes with ≥ are at least this big." }
        return "Measured on this Mac just now. Nothing leaves it."
    }

    // MARK: Rows

    private func bytes(_ value: Int64) -> String { FileSizeHelper.formatBytes(value) }

    @ViewBuilder private var snapshotsRow: some View {
        switch model.snapshots {
        case .loading:
            SystemDataRow(icon: "clock.arrow.circlepath", title: "Local Time Machine snapshots", chip: .safe,
                          sentence: "Copies Time Machine keeps on this Mac between backups.",
                          loading: "Asking Time Machine…")
        case .failed:
            SystemDataRow(icon: "clock.arrow.circlepath", title: "Local Time Machine snapshots", chip: .safe,
                          sentence: "Furl couldn't ask Time Machine. Open Time Machine settings to see snapshots.",
                          size: "—", note: "couldn't read", sizeMuted: true)
        case .loaded(let list) where list.count == 0:
            SystemDataRow(icon: "clock.arrow.circlepath", title: "Local Time Machine snapshots", chip: .safe,
                          sentence: "Copies Time Machine keeps on this Mac between backups. There are none right now.",
                          size: "None", sizeMuted: true, extra: thinNote)
        case .loaded(let list):
            SystemDataRow(icon: "clock.arrow.circlepath", title: "Local Time Machine snapshots", chip: .safe,
                          sentence: "Copies Time Machine keeps on this Mac between backups. Thinning removes older ones; your backup disk isn't touched.",
                          size: list.count == 1 ? "1 snapshot" : "\(list.count) snapshots",
                          note: "size is part of purgeable",
                          action: AnyView(
                            Button(model.isThinning ? "Thinning…" : "Thin snapshots") { confirmThin = true }
                                .buttonStyle(SweepButtonStyle(kind: .secondary, height: 28))
                                .disabled(model.isThinning)
                          ),
                          extra: thinNote)
        }
    }

    private var thinNote: AnyView? {
        guard let message = model.thinMessage else { return nil }
        return AnyView(
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.sweepDeep)
                .padding(.leading, 42)
        )
    }

    private var purgeableRow: some View {
        let value = snapshot.purgeableBytes
        return SystemDataRow(icon: "sparkles", title: "Purgeable space", chip: .clearsItself,
                             sentence: "Space macOS frees by itself when it needs room: snapshots, iCloud copies and some caches.",
                             size: value > 0 ? "≈ " + bytes(value) : bytes(0),
                             note: value > 0 ? "already counted as available" : nil,
                             sizeMuted: value == 0)
    }

    @ViewBuilder private var swapRow: some View {
        let sentence = "Memory macOS parked on disk, plus a copy of memory for sleep. It shrinks after a restart."
        switch model.volumes {
        case .loading:
            SystemDataRow(icon: "memorychip", title: "Swap and sleep image", chip: .clearsOnRestart,
                          sentence: sentence, loading: "Measuring…")
        case .failed:
            SystemDataRow(icon: "memorychip", title: "Swap and sleep image", chip: .clearsOnRestart,
                          sentence: sentence, size: "—", note: "couldn't read", sizeMuted: true)
        case .loaded(let v):
            SystemDataRow(icon: "memorychip", title: "Swap and sleep image", chip: .clearsOnRestart,
                          sentence: sentence, size: bytes(v.vmBytes),
                          note: model.swapUsed.map { $0 > 0 ? "\(bytes($0)) in use as swap" : "no swap in use" })
        }
    }

    private var cachesRow: some View {
        let scanned = state.hasScannedJunk
        return SystemDataRow(
            icon: "square.stack.3d.up", title: "App and developer caches", chip: .safe,
            sentence: scanned
                ? "Files apps and tools rebuild when needed. Furl already lists them in Caches & Junk."
                : "Run a scan to measure caches. Furl lists them in Caches & Junk.",
            size: scanned ? bytes(state.totalJunkReclaimableBytes) : "—",
            note: scanned ? "from your last scan" : "not scanned yet",
            sizeMuted: !scanned,
            action: AnyView(
                Button {
                    go(to: .junk)
                    if !scanned { Task { await state.scanJunk() } }
                } label: {
                    HStack(spacing: 6) {
                        Text(scanned ? "Open Caches & Junk" : "Scan Caches & Junk")
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(SweepButtonStyle(kind: .secondary, height: 28))
            )
        )
    }

    @ViewBuilder private var appDataRow: some View {
        let sentence = "Settings, libraries and saved work apps keep in Application Support. Deleting it can lose your work."
        switch model.appData {
        case .loading:
            SystemDataRow(icon: "folder", title: "App data", chip: .checkFirst, sentence: sentence,
                          loading: "Measuring folders…")
        case .failed:
            SystemDataRow(icon: "folder", title: "App data", chip: .checkFirst, sentence: sentence,
                          size: "—", note: "couldn't read", sizeMuted: true)
        case .loaded(let summary):
            let partial = summary.unreadableCount > 0
            SystemDataRow(
                icon: "folder", title: "App data", chip: .checkFirst, sentence: sentence,
                size: (partial ? "≥ " : "") + bytes(summary.totalBytes),
                note: partial ? "some folders unreadable" : "\(summary.folders.count) folders",
                action: summary.folders.isEmpty ? nil : AnyView(
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showFolders.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(showFolders ? "Hide folders" : "Show folders")
                            Image(systemName: showFolders ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sweep)
                    }
                    .buttonStyle(.plain)
                ),
                extra: showFolders ? AnyView(AppDataFolderList(state: state, summary: summary, onReview: { go(to: .apps) })) : nil
            )
        }
    }

    @ViewBuilder private var macOSRow: some View {
        let sentence = "The read-only macOS system, recovery and downloaded updates. macOS manages this space."
        switch model.volumes {
        case .loading:
            SystemDataRow(icon: "gearshape", title: "macOS and other system files", chip: .macOSManages,
                          sentence: sentence, loading: "Measuring…", isLast: true)
        case .failed:
            SystemDataRow(icon: "gearshape", title: "macOS and other system files", chip: .macOSManages,
                          sentence: sentence, size: "—", note: "couldn't read", sizeMuted: true, isLast: true)
        case .loaded(let v):
            SystemDataRow(icon: "gearshape", title: "macOS and other system files", chip: .macOSManages,
                          sentence: sentence, size: bytes(v.macOSBytes), isLast: true)
        }
    }

    private func go(to section: SidebarSection) {
        state.selectedSection = section
        onClose()
    }
}

// MARK: - Chip and legend

/// SystemData board chips. Safe and Check first are the WhySafe chips; the three "macOS handles it"
/// words share one neutral chip with the same geometry (11 pt semibold, 2×7, radius 6).
enum SystemDataChip {
    case safe, checkFirst, clearsItself, clearsOnRestart, macOSManages

    var label: String {
        switch self {
        case .safe: return RiskTier.safe.label
        case .checkFirst: return RiskTier.checkFirst.label
        case .clearsItself: return "Clears itself"
        case .clearsOnRestart: return "Clears on restart"
        case .macOSManages: return "macOS manages"
        }
    }

    var help: String {
        switch self {
        case .safe: return "Safe: comes back by itself, or macOS keeps what matters."
        case .checkFirst: return "Check first: \(RiskTier.checkFirst.meaning)"
        case .clearsItself: return "Clears itself: macOS frees this when it needs room."
        case .clearsOnRestart: return "Clears on restart: restarting your Mac shrinks it."
        case .macOSManages: return "macOS manages: nothing for you to do here."
        }
    }
}

struct SystemDataChipView: View {
    let chip: SystemDataChip

    var body: some View {
        switch chip {
        case .safe: RiskChip(tier: .safe, help: chip.help)
        case .checkFirst: RiskChip(tier: .checkFirst, help: chip.help)
        default:
            Text(chip.label)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .foregroundStyle(Theme.inkSecondary)
                .background(Theme.accentGray.bg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .help(chip.help)
                .accessibilityLabel(chip.help)
        }
    }
}

/// The legend line under the summary (RiskLegend geometry): padding 8×12, radius 9, subtle surface.
struct SystemDataLegend: View {
    var body: some View {
        FlowRow(spacing: 6) {
            item(.safe, "comes back by itself, or macOS keeps what matters.")
            item(.checkFirst, "probably fine, but only you know.")
            item(.clearsItself, "macOS handles it.")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What the labels mean")
    }

    private func item(_ chip: SystemDataChip, _ text: String) -> some View {
        HStack(spacing: 6) {
            SystemDataChipView(chip: chip)
            Text(text).lineLimit(1)
        }
        .padding(.trailing, 12)
    }
}

// MARK: - Row

struct SystemDataRow: View {
    let icon: String
    let title: String
    let chip: SystemDataChip
    let sentence: String
    var size: String? = nil
    var note: String? = nil
    var sizeMuted = false
    /// Shown instead of the size while this part is measured.
    var loading: String? = nil
    var action: AnyView? = nil
    var extra: AnyView? = nil
    var isLast = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        SystemDataChipView(chip: chip)
                    }
                    Text(sentence)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 6) {
                    if let loading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(loading)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    } else if let size {
                        Text(size)
                            .font(Theme.display(17))
                            .foregroundStyle(sizeMuted ? Theme.inkSecondary : Theme.ink)
                            .monospacedDigit()
                        if let note {
                            Text(note)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    if let action { action }
                }
                .frame(minWidth: 120, alignment: .trailing)
            }
            if let extra { extra }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            if !isLast { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - App data folders

/// SystemData board: the expanded App data list. Biggest folders, leftovers of removed apps flagged
/// "App removed". Nothing deletes here; leftovers go to the Trash from Apps & Leftovers.
struct AppDataFolderList: View {
    @ObservedObject var state: AppState
    let summary: SystemDataService.AppDataSummary
    let onReview: () -> Void

    var body: some View {
        let leftoverPaths = Set(state.orphanedGroups.flatMap(\.items).filter { $0.location == .applicationSupport }.map(\.path))
        let grouping = AppDataGrouping(summary: summary, leftoverPaths: leftoverPaths)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("BIGGEST FOLDERS IN ~/LIBRARY/APPLICATION SUPPORT")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if grouping.leftoverCount > 0 {
                    Text("\(grouping.leftoverCount) \(grouping.leftoverCount == 1 ? "leftover" : "leftovers") · \(FileSizeHelper.formatBytes(grouping.leftoverBytes))")
                        .monospacedDigit()
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.3)
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Theme.surfaceSubtle)

            ForEach(grouping.rows) { row in
                HStack(spacing: 8) {
                    Text(row.folder.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if row.isLeftover {
                        Text("App removed")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.warning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Spacer(minLength: 8)
                    Text(FileSizeHelper.formatBytes(row.folder.bytes))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkSecondary)
                        .monospacedDigit()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.folder.path)])
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Show in Finder")
                    .accessibilityLabel("Show \(row.folder.name) in Finder")
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }

            HStack(spacing: 8) {
                Text(footerText(grouping))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if grouping.leftoverCount > 0 {
                    Button(action: onReview) {
                        HStack(spacing: 6) {
                            Text("Review \(grouping.leftoverCount) \(grouping.leftoverCount == 1 ? "leftover" : "leftovers")")
                            Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .buttonStyle(SweepButtonStyle(kind: .secondary, height: 26))
                } else if !state.hasScannedApps {
                    Button {
                        onReview()
                        Task { await state.scanApps() }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Scan Apps")
                            Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .buttonStyle(SweepButtonStyle(kind: .secondary, height: 26))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .padding(.leading, 42)
    }

    private func footerText(_ grouping: AppDataGrouping) -> String {
        let more = grouping.hiddenCount > 0
            ? "and \(grouping.hiddenCount) more \(grouping.hiddenCount == 1 ? "folder" : "folders") (\(FileSizeHelper.formatBytes(grouping.hiddenBytes))). "
            : ""
        if grouping.leftoverCount > 0 { return more + "Leftovers go to the Trash from Apps & Leftovers." }
        if !state.hasScannedApps { return more + "Scan Apps to flag folders of apps you removed." }
        return more + "No leftovers of removed apps here."
    }
}
