import AppKit
import SwiftUI

/// CloudCleanup board: files already safe in iCloud Drive and other clouds, made online-only.
struct CloudCleanupView: View {
    @ObservedObject var store: CloudStore
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Cloud Cleanup",
                         subtitle: "Files already safe in the cloud. Make them online-only to free space here. Nothing is deleted.") {
                Button {
                    store.scan()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SweepButtonStyle(kind: .secondary, height: 30))
                .disabled(store.isScanning || store.isRunning)
            }

            if store.isScanning || store.result == nil {
                loading
            } else if let result = store.result {
                if result.allFiles.isEmpty {
                    if result.unsupported.isEmpty {
                        empty(result)
                    } else {
                        unsupportedOnly(result)
                    }
                } else {
                    list(result)
                }
            }
        }
        .cleanSlateScreen()
        .onAppear { store.scanIfNeeded() }
        .overlay(alignment: .bottom) { toast }
        .animation(.easeInOut(duration: 0.2), value: store.lastRun)
        .sheet(isPresented: $confirming) {
            CloudConfirmSheet(
                count: store.selectedFiles.count,
                bytes: store.selectedBytes,
                clouds: store.providerNames(for: store.selectedFiles.map(\.path)),
                onConfirm: { confirming = false; store.makeSelectedOnlineOnly() },
                onCancel: { confirming = false }
            )
        }
    }

    // MARK: - States

    private var loading: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking which files are safely in the cloud…")
                        .font(Theme.bodyStrong)
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text("\(store.progress.checked.formatted()) files · \(FileSizeHelper.formatBytes(store.progress.bytes)) so far")
                        .font(Theme.body.monospacedDigit())
                        .foregroundStyle(Theme.inkSecondary)
                }
                ScanStripBar(fraction: nil)
                    .frame(height: 4)
                    .clipShape(Capsule())
                if !store.progress.current.isEmpty {
                    Text(displayPath(store.progress.current))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .card(padding: 16, radius: 12)
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 16)

            GroupCard {
                HStack(spacing: 10) {
                    Image(systemName: "icloud").foregroundStyle(Theme.sweep)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("iCloud Drive").font(Theme.bodyStrong)
                        Text("Still checking…").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    }
                    Spacer()
                    Text("—").foregroundStyle(Theme.inkSecondary)
                }
            } content: {
                ForEach(0..<4, id: \.self) { index in
                    GroupRow {
                        HStack(spacing: 10) {
                            Image(systemName: "folder").foregroundStyle(Theme.controlBorder)
                            VStack(alignment: .leading, spacing: 6) {
                                skeleton(width: [180, 140, 210, 120][index])
                                skeleton(width: [110, 130, 90, 120][index])
                            }
                            Spacer()
                            skeleton(width: 48)
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 12)
            Spacer(minLength: 0)
            footerBar(text: Text("Nothing is selected until the check finishes. Only files the cloud has confirmed are offered."),
                      button: "Make online-only", enabled: false)
        }
    }

    private func skeleton(width: CGFloat) -> some View {
        Capsule().fill(Theme.hairline).frame(width: width, height: 10)
    }

    private func empty(_ result: CloudScanResult) -> some View {
        let names = result.providers.map(\.name)
        let message = names.isEmpty
            ? "Furl didn’t find iCloud Drive or another cloud folder on this Mac."
            : "Your cloud files are already online-only. Furl checked \(ListFormatter.localizedString(byJoining: Array(NSOrderedSet(array: names)) as? [String] ?? names)): none of it can be freed."
        return VStack(spacing: 12) {
            EmptyStatePlaceholder(systemImage: "checkmark", title: "Nothing to free", message: message)
                .fixedSize(horizontal: false, vertical: true)
            Text("Files you open download again and show up here once you haven’t opened them for 30 days.")
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
            Button("Rescan") { store.scan() }
                .buttonStyle(SweepButtonStyle(kind: .secondary, height: 30))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unsupportedOnly(_ result: CloudScanResult) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 10) {
                    Image(systemName: "icloud")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(width: 56, height: 56)
                        .background(Theme.hairline, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text("Furl can’t free these clouds")
                        .font(Theme.display(22, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text("They don’t tell macOS which files are safely uploaded, so Furl won’t touch them. You can still free space from Finder or from each app.")
                        .font(Theme.body)
                        .lineSpacing(3)
                        .foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                }
                .padding(.top, 26)
                .padding(.bottom, 10)
                unsupportedCard(result.unsupported)
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 20)
        }
    }

    // MARK: - List

    private func list(_ result: CloudScanResult) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    providerStrip(result)
                    DiskSegmented(options: CloudStore.Filter.allCases, selection: $store.filter, title: filterTitle, height: 26)
                    ForEach(result.supported) { provider in
                        let groups = store.visibleGroups(in: provider)
                        if !groups.isEmpty { providerCard(provider, groups: groups) }
                    }
                    if store.filter == .stale && store.groupCount(.stale) == 0 {
                        Text("You’ve opened all of these in the last 30 days. Choose All downloaded files to see them.")
                            .font(Theme.body)
                            .foregroundStyle(Theme.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                    }
                    if !result.unsupported.isEmpty { unsupportedCard(result.unsupported) }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, 16)
            }
            if let error = store.errorText {
                Text(error)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.danger)
                    .lineLimit(2)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            let selected = store.selectedFiles
            footerBar(
                text: Text("\(selected.count.formatted()) file\(selected.count == 1 ? "" : "s")").font(Theme.bodyStrong).foregroundColor(Theme.ink)
                    + Text(" · \(FileSizeHelper.formatBytes(store.selectedBytes)) selected · files you opened in the last 30 days are never selected for you"),
                button: store.isRunning
                    ? "Freeing \(store.runDone.formatted()) of \(store.runTotal.formatted())…"
                    : "Make \(FileSizeHelper.formatBytes(store.selectedBytes)) online-only",
                enabled: !selected.isEmpty && !store.isRunning
            )
        }
    }

    private func filterTitle(_ filter: CloudStore.Filter) -> String {
        let count = store.groupCount(filter)
        let folders = "\(count) folder\(count == 1 ? "" : "s")"
        switch filter {
        case .stale: return "Not opened in 30+ days · \(folders)"
        case .all: return "All downloaded files · \(folders)"
        }
    }

    private func providerStrip(_ result: CloudScanResult) -> some View {
        let shown = Array((result.supported + result.unsupported).prefix(3))
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, shown.count)), spacing: 12) {
            ForEach(shown) { provider in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: provider.isSupported ? "icloud" : "info.circle")
                            .foregroundStyle(provider.isSupported ? Theme.sweep : Theme.inkSecondary)
                        Text(provider.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.ink.opacity(0.8))
                    }
                    Text(FileSizeHelper.formatBytes(provider.localBytes))
                        .font(Theme.display(22, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(provider.isSupported ? Theme.ink : Theme.inkSecondary)
                    Text(provider.isSupported
                         ? "on this Mac · \(FileSizeHelper.formatBytes(store.staleBytes(in: provider))) not opened in 30+ days"
                         : "can’t be freed here · see below")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: 14, radius: 12)
            }
        }
    }

    private func providerCard(_ provider: CloudProvider, groups: [CloudGroup]) -> some View {
        let files = groups.flatMap(\.files)
        return GroupCard {
            HStack(spacing: 10) {
                checkbox(store.checkState(files)) { store.toggle(files) }
                    .accessibilityLabel("Select all in \(provider.name)")
                Image(systemName: "icloud").foregroundStyle(Theme.sweep)
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.name).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
                    Text("\(files.count.formatted()) file\(files.count == 1 ? "" : "s") downloaded and uploaded · shown by top folder")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
                Spacer(minLength: 8)
                Button("Select not opened in 30+ days") { store.selectDefault(in: provider) }
                    .buttonStyle(SweepLinkStyle())
                    .font(.system(size: 12, weight: .medium))
                Text(FileSizeHelper.formatBytes(files.reduce(0) { $0 + $1.sizeBytes }))
                    .font(Theme.bodyStrong)
                    .monospacedDigit()
                    .frame(width: 76, alignment: .trailing)
            }
        } content: {
            ForEach(groups) { group in
                groupRows(group)
            }
        }
    }

    @ViewBuilder
    private func groupRows(_ group: CloudGroup) -> some View {
        let state = store.checkState(group.files)
        let isOpen = store.expanded.contains(group.id)
        let single = group.files.count == 1 && group.files[0].path == group.path
        row(selected: state != .off) {
            HStack(spacing: 10) {
                checkbox(state) { store.toggle(group.files) }
                    .accessibilityLabel("Select \(group.name)")
                if single {
                    Color.clear.frame(width: 12)
                } else {
                    Button {
                        if isOpen { store.expanded.remove(group.id) } else { store.expanded.insert(group.id) }
                    } label: {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.inkSecondary)
                            .frame(width: 12, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isOpen ? "Collapse \(group.name)" : "Expand \(group.name)")
                }
                Image(systemName: single ? "doc" : "folder")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.name).font(Theme.bodyStrong).foregroundStyle(Theme.ink).lineLimit(1)
                        if group.isShared { sharedTag }
                    }
                    Text(groupDetail(group, single: single))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                sizeText(group.sizeBytes)
            }
        }
        .pathContextMenu(group.path)
        if isOpen {
            ForEach(group.files.prefix(8)) { file in
                row(selected: store.selection.contains(file.path), indent: true) {
                    HStack(spacing: 10) {
                        checkbox(store.selection.contains(file.path) ? .on : .off) { store.toggle([file]) }
                            .accessibilityLabel("Select \(file.name)")
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(file.name).font(Theme.body.weight(.medium)).foregroundStyle(Theme.ink)
                                    .lineLimit(1).truncationMode(.middle)
                                if file.isShared { sharedTag }
                            }
                            Text(lastOpenedText(file.lastOpened))
                                .font(Theme.caption)
                                .foregroundStyle(Theme.inkSecondary)
                        }
                        Spacer(minLength: 8)
                        sizeText(file.sizeBytes)
                    }
                }
                .pathContextMenu(file.path)
            }
            if group.files.count > 8 {
                row(selected: false, indent: true) {
                    Text("\(group.files.count - 8) smaller file\(group.files.count - 8 == 1 ? "" : "s") in this folder follow its checkbox")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
        }
    }

    private func unsupportedCard(_ providers: [CloudProvider]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Theme.inkSecondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(provider.name) · \(FileSizeHelper.formatBytes(provider.localBytes)) on this Mac")
                            .font(Theme.bodyStrong)
                            .foregroundStyle(Theme.ink)
                        Text("\(provider.name) doesn’t tell macOS which files are uploaded, so Furl leaves it alone. In Finder, right-click a folder and choose Remove Download.")
                            .font(.system(size: 12))
                            .lineSpacing(2)
                            .foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Show in Finder") {
                        if let path = provider.rootPaths.first { store.revealInFinder(path) }
                    }
                    .buttonStyle(SweepButtonStyle(kind: .secondary, height: 28))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Theme.surfaceSubtle)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }

    // MARK: - Pieces

    private func row<Content: View>(selected: Bool, indent: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.leading, indent ? 52 : 14)
            .padding(.trailing, 14)
            .padding(.vertical, indent ? 8 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.mintTint : Color.clear)
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func checkbox(_ state: CloudStore.CheckState, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(state == .off ? Theme.surface : Theme.sweep)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(state == .off ? Theme.controlBorder : Color.clear, lineWidth: 1)
                switch state {
                case .on:
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(Theme.onSweep)
                case .mixed:
                    Capsule().fill(Theme.onSweep).frame(width: 8, height: 2)
                case .off:
                    EmptyView()
                }
            }
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(state == .on ? "Selected" : state == .mixed ? "Partly selected" : "Not selected")
    }

    private var sharedTag: some View {
        Text("Shared")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.memory)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Theme.memoryTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .help("Shared with others. Never selected for you.")
    }

    private func sizeText(_ bytes: Int64) -> some View {
        Text(FileSizeHelper.formatBytes(bytes))
            .font(Theme.bodyStrong)
            .monospacedDigit()
            .foregroundStyle(Theme.ink)
            .frame(width: 76, alignment: .trailing)
    }

    private func groupDetail(_ group: CloudGroup, single: Bool) -> String {
        let latest = group.files.compactMap(\.lastOpened).max()
        if single { return lastOpenedText(latest) }
        let count = "\(group.files.count.formatted()) file\(group.files.count == 1 ? "" : "s")"
        return latest.map { "\(count) · last opened \(relative($0))" } ?? count
    }

    private func lastOpenedText(_ date: Date?) -> String {
        date.map { "Last opened \(relative($0))" } ?? "Never opened"
    }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// "~/Library/Mobile Documents/com~apple~CloudDocs/A/B" → "iCloud Drive › A › B".
    private func displayPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        var p = path
        let drive = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        let storage = home + "/Library/CloudStorage/"
        if p.hasPrefix(drive) {
            p = "iCloud Drive" + p.dropFirst(drive.count)
        } else if p.hasPrefix(storage) {
            let rest = p.dropFirst(storage.count)
            let folder = rest.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
            p = CloudScanner.providerName(forCloudStorageFolder: folder) + rest.dropFirst(folder.count)
        } else if p.hasPrefix(home) {
            p = "~" + p.dropFirst(home.count)
        }
        return p.replacingOccurrences(of: "/", with: " › ")
    }

    private func footerBar(text: Text, button: String, enabled: Bool) -> some View {
        HStack(spacing: 12) {
            text
                .font(Theme.body)
                .foregroundStyle(Theme.ink.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if store.isRunning { ProgressView().controlSize(.small) }
            Button(button) { confirming = true }
                .buttonStyle(SweepButtonStyle(kind: .primary, height: 36))
                .monospacedDigit()
                .disabled(!enabled)
        }
        .padding(.horizontal, Theme.Space.page)
        .frame(height: 64)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    @ViewBuilder
    private var toast: some View {
        if let run = store.lastRun {
            HStack(spacing: 14) {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.mint)
                Text("Made \(FileSizeHelper.formatBytes(run.bytes)) online-only. It’s still in the cloud."
                     + (run.skipped > 0 ? " \(run.skipped) changed since the scan and were left alone." : ""))
                    .font(Theme.body)
                    .foregroundStyle(Theme.onToast)
                Button("Download Again") { Task { await store.downloadAgainLastRun() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.onToast)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Theme.toastUndoFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Button {
                    store.lastRun = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.onToast.opacity(0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .background(Theme.toastBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.toastBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
            .padding(.bottom, 84)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// CloudCleanup board's confirm: what happens, that nothing is deleted, and the re-check before acting.
private struct CloudConfirmSheet: View {
    let count: Int
    let bytes: Int64
    let clouds: [String]
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.sweep)
                .frame(width: 40, height: 40)
                .background(Theme.mintTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            Text("Make \(count.formatted()) file\(count == 1 ? "" : "s") online-only?")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text("This frees \(FileSizeHelper.formatBytes(bytes)) on this Mac. The files stay in \(cloudList) and download again when you open them, so you need to be online to open them.")
                .font(Theme.body)
                .lineSpacing(3)
                .foregroundStyle(Theme.ink.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            Text("Furl checks each file is still uploaded right before it frees it. Anything that changed is left alone.")
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(SweepButtonStyle(kind: .secondary, height: 30))
                    .keyboardShortcut(.cancelAction)
                Button("Make Online-Only", action: onConfirm)
                    .buttonStyle(SweepButtonStyle(kind: .primary, height: 30))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 420)
        .background(Theme.surface)
    }

    private var cloudList: String {
        clouds.isEmpty ? "the cloud" : ListFormatter.localizedString(byJoining: clouds)
    }
}
