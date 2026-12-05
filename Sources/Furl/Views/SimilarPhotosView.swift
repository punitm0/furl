import AppKit
import ImageIO
import SwiftUI

/// The two kinds of finds on the Duplicates screen (SimilarPhotos board).
enum DuplicatesMode: String, CaseIterable {
    case identical, similar

    var title: String { self == .identical ? "Identical files" : "Similar photos" }
}

/// Similar photos tab of Duplicates (SimilarPhotos board): groups of near-identical photos with a
/// suggested keeper, plus old screenshots.
struct SimilarPhotosPane: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: SimilarPhotosStore
    @Binding var mode: DuplicatesMode
    let searchText: String
    @State private var showFolders = false
    @State private var showConfirm = false
    @State private var showAllScreenshots = false

    private static let tileWidth: CGFloat = 148
    private static let screenshotPreview = 12

    private var filteredGroups: [SimilarPhotoGroup] {
        guard !searchText.isEmpty else { return store.groups }
        return store.groups.filter { $0.photos.contains { matches($0) } }
    }

    private var filteredScreenshots: [SimilarPhoto] {
        searchText.isEmpty ? store.screenshots : store.screenshots.filter(matches)
    }

    private func matches(_ photo: SimilarPhoto) -> Bool {
        photo.name.localizedCaseInsensitiveContains(searchText) || photo.path.localizedCaseInsensitiveContains(searchText)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if showFolders { foldersPanel }
            if !store.photoLibraries.isEmpty { photosLibraryNote }

            if store.isScanning {
                scanningState
            } else if !store.hasScanned {
                EmptyStatePlaceholder(
                    systemImage: "photo.on.rectangle.angled",
                    title: "Find Similar Photos",
                    message: "Finds photos that look almost the same, like bursts, edits and re-saves, plus screenshots older than 30 days. Everything stays on this Mac.",
                    buttonTitle: "Find Similar Photos"
                ) { Task { await store.scan(state: state) } }
            } else if store.isEmpty {
                EmptyStatePlaceholder(systemImage: "checkmark", title: "No similar photos found",
                                      message: "Furl checks again on every scan. Nothing to do here.")
            } else if filteredGroups.isEmpty && filteredScreenshots.isEmpty {
                EmptyStatePlaceholder(systemImage: "checkmark.seal", title: "No Matches", message: "Try a different search.")
            } else {
                results
                SelectionActionBar(
                    selectedCount: store.selection.count,
                    totalCount: store.selectableCount,
                    selectedBytes: store.selectedBytes,
                    actionTitle: state.deletionMode == .moveToTrash ? "Move to Trash" : "Delete",
                    actionKind: state.deletionMode == .permanent ? .danger : .primary,
                    isBusy: state.isCleaning || store.isScanning,
                    selectAllTitle: "Select Close Matches",
                    onSelectAll: { store.selectCloseMatches() },
                    onSelectNone: { store.selection.removeAll() },
                    onAction: { showConfirm = true }
                )
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $showConfirm, titleVisibility: .visible) {
            Button("\(state.deletionMode.rawValue) (\(FileSizeHelper.formatBytes(store.selectedBytes)))", role: .destructive) {
                Task { await store.removeSelected(state: state) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(state.deletionMode == .moveToTrash
                 ? "The photo marked Keep stays in each group. You can put the others back from History."
                 : "The photo marked Keep stays in each group. The others will be permanently deleted.")
        }
    }

    private var confirmTitle: String {
        let n = store.selection.count
        let verb = state.deletionMode == .moveToTrash ? "Move \(n) photo\(n == 1 ? "" : "s") to the Trash?" : "Delete \(n) photo\(n == 1 ? "" : "s")?"
        return verb
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            DiskSegmented(options: DuplicatesMode.allCases, selection: $mode, title: \.title, height: 20)
            Button {
                showFolders.toggle()
            } label: {
                Label("\(store.roots.count) Folders", systemImage: showFolders ? "chevron.up" : "folder")
            }
            Spacer()
            Button {
                Task { await store.scan(state: state) }
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .buttonStyle(ToolbarButtonStyle())
            .disabled(store.isScanning)
        }
        .controlSize(.small)
        .font(.system(size: 12))
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 10)
        .background(Theme.ground)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private var foldersPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.roots, id: \.self) { root in
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Theme.sweep)
                    Text(NeverScanRequest.abbreviate(root))
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button { store.removeRoot(root) } label: {
                        Image(systemName: "minus.circle").foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.borderless)
                }
                .frame(height: 22)
            }
            HStack(spacing: 8) {
                Button { store.addRoot() } label: { Label("Add Folder…", systemImage: "plus") }
                Button("Reset") { store.resetRoots() }
                Spacer()
                Text("Hidden files, app bundles, Photos libraries and code projects are skipped.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .controlSize(.small)
            .font(.system(size: 12))
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    /// SimilarPhotos board, Photos library note: one quiet line, never a way into the library.
    private var photosLibraryNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").font(.system(size: 12))
            Text("Your Photos library is skipped, because deleting files inside it from outside Photos would damage it.")
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        .help(store.photoLibraries.map(NeverScanRequest.abbreviate).joined(separator: "\n"))
    }

    private var scanningState: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.large)
            Text(store.phase.isEmpty ? "Looking for photos…" : store.phase + "…")
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkSecondary)
            if store.stepsTotal > 0 {
                Text("\(store.stepsDone.formatted()) of \(store.stepsTotal.formatted()) photos")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.inkTertiary)
            }
            ScanStripBar(fraction: store.stepsTotal > 0 ? Double(store.stepsDone) / Double(store.stepsTotal) : nil)
                .frame(width: 220)
                .clipShape(Capsule())
            CancelRunButton(title: "Stop scan", compact: true) { store.stopScan() }
            Text("Esc stops · Everything stays on this Mac")
                .font(.system(size: 11))
                .foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Results

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(filteredGroups) { group in
                    groupHeader(icon: group.kind == .burst ? "square.stack" : "photo", title: group.title,
                                subtitle: group.subtitle,
                                trailing: "\(FileSizeHelper.formatBytes(group.reclaimableBytes)) reclaimable")
                    tileGrid(group.photos) { photo in
                        PhotoTile(photo: photo, match: group.match(photo), width: Self.tileWidth,
                                  selection: $store.selection, meta: "\(photo.dimensions) · \(FileSizeHelper.formatBytes(photo.sizeBytes))")
                    }
                }
                if !filteredScreenshots.isEmpty { screenshotSection }
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border, lineWidth: 1))
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var screenshotSection: some View {
        let shots = filteredScreenshots
        let shown = showAllScreenshots ? shots : Array(shots.prefix(Self.screenshotPreview))
        groupHeader(icon: "camera.viewfinder", title: "Screenshots older than 30 days", subtitle: screenshotSubtitle(shots),
                    trailing: FileSizeHelper.formatBytes(shots.reduce(0) { $0 + $1.sizeBytes })) {
            Button("Select All \(shots.count)") { store.selection.formUnion(shots.map(\.path)) }
                .buttonStyle(SweepLinkStyle())
                .font(.system(size: 12, weight: .medium))
        }
        tileGrid(shown) { photo in
            PhotoTile(photo: photo, match: nil, width: Self.tileWidth, selection: $store.selection,
                      meta: "\(photo.modified?.relativeDescription ?? "") · \(FileSizeHelper.formatBytes(photo.sizeBytes))")
        }
        if shots.count > Self.screenshotPreview && !showAllScreenshots {
            Button("Show all \(shots.count)") { showAllScreenshots = true }
                .buttonStyle(SweepLinkStyle())
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
    }

    /// "142 screenshots in ~/Desktop" when they share a folder.
    private func screenshotSubtitle(_ shots: [SimilarPhoto]) -> String {
        let count = "\(shots.count) screenshot\(shots.count == 1 ? "" : "s")"
        let folders = Set(shots.map { ($0.path as NSString).deletingLastPathComponent })
        if folders.count == 1, let folder = folders.first { return "\(count) in \(NeverScanRequest.abbreviate(folder))" }
        return count
    }

    private func groupHeader(icon: String, title: String, subtitle: String, trailing: String,
                             @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer()
            extra()
            Text(trailing)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.sweep)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(Theme.surfaceSubtle)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func tileGrid(_ photos: [SimilarPhoto], @ViewBuilder tile: @escaping (SimilarPhoto) -> PhotoTile) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileWidth, maximum: Self.tileWidth), spacing: 12, alignment: .top)],
                  alignment: .leading, spacing: 12) {
            ForEach(photos) { photo in
                tile(photo)
                    .onTapGesture(count: 2) { DeletionService.revealInFinder(photo.path) }
                    .pathContextMenu(photo.path, dontScan: state.neverScanFolder(forFile: photo.path).map { folder in
                        { state.requestNeverScan(folder: folder, from: .duplicates) }
                    })
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// One photo: thumbnail with its checkbox (or Keep badge), Review chip, name and one line of facts.
struct PhotoTile: View {
    let photo: SimilarPhoto
    /// nil for screenshots (no keeper, no chips).
    let match: SimilarMatch?
    let width: CGFloat
    @Binding var selection: Set<String>
    let meta: String

    private var height: CGFloat { (width * 112 / 148).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                PhotoThumbnail(path: photo.path, size: CGSize(width: width, height: height))
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
            .overlay {
                if match == .keeper {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.sweep, lineWidth: 2).padding(-1)
                }
            }
            .overlay(alignment: .topLeading) {
                if match != .keeper {
                    SelectionCheckbox(id: photo.path, selection: $selection)
                        .padding(4)
                        .background(Theme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .padding(4)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Group {
                    if match == .keeper {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy))
                            Text("Keep")
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.onSweep)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.sweep, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .help("Furl suggests keeping this one: the highest resolution, then the sharpest, then the newest.")
                    } else if match == .review {
                        BadgeView(text: "Review", color: Theme.warning,
                                  help: "Looks alike but not the same shot. It stays unticked; tick it only if you don't need it.")
                    }
                }
                .padding(6)
            }
            .contentShape(Rectangle())
            .onTapGesture { if match != .keeper { toggle() } }

            VStack(alignment: .leading, spacing: 1) {
                Text(photo.name)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(meta)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            .help(NeverScanRequest.abbreviate(photo.path))
        }
        .frame(width: width, alignment: .leading)
    }

    private func toggle() {
        if selection.contains(photo.path) { selection.remove(photo.path) } else { selection.insert(photo.path) }
    }
}

/// A small thumbnail read with ImageIO off the main actor, cached for the session.
struct PhotoThumbnail: View {
    let path: String
    let size: CGSize
    @State private var image: NSImage?

    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        ZStack {
            Theme.surfaceSubtle
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(Theme.inkSecondary.opacity(0.5))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: path) {
            if let cached = Self.cache.object(forKey: path as NSString) { image = cached; return }
            let path = path
            let maxPixel = Int(max(size.width, size.height) * 2)
            let cg = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
                return SimilarPhotoScanner.thumbnail(source, maxPixel: maxPixel)
            }.value
            guard let cg, !Task.isCancelled else { return }
            let loaded = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            Self.cache.setObject(loaded, forKey: path as NSString)
            image = loaded
        }
    }
}
