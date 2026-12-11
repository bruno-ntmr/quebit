import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import QueBitCore

/// Sheets presented over the main window.
enum MainSheet: Identifiable {
    case add(PendingAdd)
    case delete(Set<String>)
    case location(Set<String>)
    case rename(String)
    case limits(Set<String>)
    case newCategory(Set<String>)
    case newTag(Set<String>)
    case serverPreferences

    var id: String {
        switch self {
        case .add(let p): "add-\(p.id)"
        case .delete(let h): "delete-\(h.sorted())"
        case .location(let h): "location-\(h.sorted())"
        case .rename(let h): "rename-\(h)"
        case .limits(let h): "limits-\(h.sorted())"
        case .newCategory(let h): "category-\(h.sorted())"
        case .newTag(let h): "tag-\(h.sorted())"
        case .serverPreferences: "server-preferences"
        }
    }
}

struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if model.showAllServers, model.canShowAllServers {
                AllServersContent()
            } else if let session = model.selectedSession {
                ServerWindowContent(session: session)
                    .id(session.id)
            } else {
                ContentUnavailableView {
                    Label("No Servers", systemImage: "server.rack")
                } description: {
                    Text("Add a qBittorrent server to get started.")
                } actions: {
                    Button("Add Server…") { openSettings() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

/// Main window for one server. Re-created when the server changes, so selection resets.
struct ServerWindowContent: View {
    @Environment(AppModel.self) private var model
    let session: ServerSession

    @State private var filter: SidebarFilter = .status(.all)
    @State private var search = ""
    @State private var selection = Set<String>()
    @SceneStorage("inspector.visible") private var showInspector = true
    @State private var sheet: MainSheet?
    @State private var importingFile = false
    @State private var quickLookURL: URL?
    @State private var scrollTarget: String?
    @State private var visibleTorrents: [Torrent]
    @State private var visibleVersion = 0
    @AppStorage(SettingsKey.detailsPlacement) private var detailsPlacement: DetailsPlacement = .trailing
    @AppStorage("details.width") private var detailsWidth: Double = 340
    /// Bottom panel height as a share of the content height, so it keeps its proportion when the window resizes.
    @AppStorage("details.heightFraction") private var detailsHeightFraction: Double = 0.35
    @AppStorage("sidebar.width") private var sidebarWidth: Double = 230

    private struct FilterKey: Equatable {
        let storeVersion: Int
        let filter: SidebarFilter
        let search: String
    }

    init(session: ServerSession) {
        self.session = session
        _visibleTorrents = State(initialValue: Self.filterTorrents(session: session, filter: .status(.all), search: ""))
    }

    private static func filterTorrents(session: ServerSession, filter: SidebarFilter, search: String) -> [Torrent] {
        session.torrents.filtered(by: filter, search: search,
                                  trackerIndex: { if case .tracker = filter { session.store.hashesByTrackerHost } else { nil } }())
    }

    private var actions: TorrentActions {
        TorrentActions(session: session, hashes: selection, present: { sheet = $0 }, quickLook: quickLookSelection)
    }

    var body: some View {
        let rows = visibleTorrents
        NavigationSplitView {
            SidebarView(session: session, filter: $filter)
                .navigationSplitViewColumnWidth(min: 200, ideal: sidebarWidth, max: 320)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                    if width >= 200 { sidebarWidth = width }   // ignore collapsed / animating states
                }
        } detail: {
            let table = TorrentTableView(session: session, torrents: rows, dataVersion: visibleVersion, selection: $selection,
                                         present: { sheet = $0 }, showInspector: { showInspector = true },
                                         quickLook: quickLookSelection, scrollTarget: $scrollTarget)
            // Details are shown only while something is selected, so the list gets the room otherwise.
            // A plain split view (not `.inspector`) keeps the toolbar and search field spanning the window.
            let detailsVisible = showInspector && !selection.isEmpty
            Group {
                switch detailsPlacement {
                case .trailing:
                    HStack(spacing: 0) {
                        table.frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                        if detailsVisible {
                            ResizeHandle(axis: .horizontal, value: $detailsWidth, range: 300...520)
                            InspectorContainer(session: session, selection: selection)
                                .frame(width: detailsWidth)
                                .frame(maxHeight: .infinity)
                        }
                    }
                case .bottom:
                    // Mail / Transmission Remote style: list on top, details underneath, resizable.
                    GeometryReader { geo in
                        let height = geo.size.height * detailsHeightFraction
                        VStack(spacing: 0) {
                            table.frame(maxWidth: .infinity, maxHeight: .infinity)
                            if detailsVisible {
                                ResizeHandle(axis: .vertical, value: $detailsHeightFraction, range: 0.2...0.75,
                                             pointsPerUnit: max(geo.size.height, 1))
                                InspectorContainer(session: session, selection: selection, layout: .wide)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: height)
                            }
                        }
                    }
                }
            }
            // Esc hides the details (the search field uses Esc itself first); a double-click brings them back.
            .onExitCommand { if showInspector { showInspector = false } }
            .safeAreaInset(edge: .bottom, spacing: 0) { StatusBar(session: session, shown: rows.count) }
        }
        .navigationTitle(filterTitle)
        .toolbar(removing: .title)   // keeps the window title for the Window menu, frees the toolbar
        .searchable(text: $search, placement: .toolbar, prompt: Text("Filter by name"))
        .toolbar { MainToolbar(session: session, actions: actions, showInspector: $showInspector,
                               addFile: { importingFile = true }, addLink: { sheet = .add(PendingAdd(links: [], files: [])) }) }
        .quickLookPreview($quickLookURL)
        .focusedSceneValue(\.torrentCommands, TorrentCommandTarget(actions: actions, toggleDetails: { showInspector.toggle() }))
        .sheet(item: $sheet) { sheet in
            sheetView(sheet)
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                handleAdd(PendingAdd(links: [], files: urls))
            }
        }
        .onDrop(of: [.fileURL, .url], isTargeted: nil, perform: handleDrop)
        .alert("Command failed", isPresented: Binding(get: { session.commandError != nil },
                                                      set: { if !$0 { session.commandError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.commandError ?? "")
        }
        .onChange(of: model.pendingAdd) { _, pending in
            if let pending { handleAdd(pending); model.pendingAdd = nil }
        }
        .onAppear {
            updateBackgroundState()
            if let pending = model.pendingAdd { handleAdd(pending); model.pendingAdd = nil }
        }
        .onDisappear { session.isInBackground = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in session.isInBackground = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in updateBackgroundState() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in updateBackgroundState() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in updateBackgroundState() }
        .onChange(of: selection) { _, new in
            // "Open With" needs the file found on this Mac before its menu is built.
            if new.count == 1, let hash = new.first, let t = session.store.torrents[hash] {
                OpenWithCache.shared.prefetch(t, config: session.config)
            }
        }
        .onChange(of: FilterKey(storeVersion: session.storeVersion, filter: filter, search: search)) { _, key in
            visibleTorrents = Self.filterTorrents(session: session, filter: key.filter, search: key.search)
            visibleVersion &+= 1
        }
        .onChange(of: session.store.torrents.count) { _, _ in
            selection.formIntersection(session.store.torrents.keys)
        }
        .onReceive(NotificationCenter.default.publisher(for: .addTorrentFile)) { _ in importingFile = true }
        .onChange(of: model.reveal?.hash, initial: true) { _, _ in
            guard let reveal = model.reveal, reveal.server == session.id else { return }
            model.reveal = nil
            filter = .status(.all)
            search = ""
            selection = [reveal.hash]
            scrollTarget = reveal.hash
        }
        .onReceive(NotificationCenter.default.publisher(for: .serverPreferences)) { _ in
            if session.capabilities.contains(.serverPreferences) { sheet = .serverPreferences }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addTorrentLink)) { _ in
            sheet = .add(PendingAdd(links: [], files: []))
        }
    }

    private var filterTitle: String {
        switch filter {
        case .status(let s): String(localized: s.titleResource)
        case .category(let c): c.isEmpty ? String(localized: "Uncategorized") : c
        case .tag(let t): t.isEmpty ? String(localized: "Untagged") : t
        case .tracker(let h): h.isEmpty ? String(localized: "Trackerless") : h
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: MainSheet) -> some View {
        switch sheet {
        case .add(let pending): AddTorrentSheet(session: session, pending: pending)
        case .delete(let hashes): DeleteSheet(session: session, hashes: hashes)
        case .location(let hashes): LocationSheet(session: session, hashes: hashes)
        case .rename(let hash): RenameSheet(session: session, hash: hash)
        case .limits(let hashes): LimitsSheet(session: session, hashes: hashes)
        case .newCategory(let hashes): NewCategorySheet(session: session, hashes: hashes)
        case .newTag(let hashes): NewTagSheet(session: session, hashes: hashes)
        case .serverPreferences: ServerPreferencesSheet(session: session)
        }
    }

    /// With "Show options when adding" off, links and files go straight to the server with its defaults.
    private func handleAdd(_ pending: PendingAdd) {
        let quick = !(UserDefaults.standard.object(forKey: SettingsKey.showAddOptions) as? Bool ?? true)
        guard quick, !(pending.links.isEmpty && pending.files.isEmpty) else { sheet = .add(pending); return }
        var files: [AddTorrentRequest.TorrentFileUpload] = []
        for url in pending.files {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { files.append(.init(fileName: url.lastPathComponent, data: data)) }
        }
        let request = AddTorrentRequest(urls: pending.links, files: files)
        session.perform { try await $0.add(request) }
    }

    /// Space / "Quick Look": previews the selected finished torrent (largest file of a folder torrent).
    private func quickLookSelection() {
        if quickLookURL != nil { quickLookURL = nil; return }   // space again closes, like Finder
        guard let hash = selection.first, let torrent = session.store.torrents[hash] else { return }
        let config = session.config
        Task {
            do { quickLookURL = try await LocalFiles.previewURL(of: torrent, config: config) }
            catch { session.commandError = error.localizedDescription }
        }
    }

    private func updateBackgroundState() {
        let visibleMain = !NSApp.isHidden && NSApp.windows.contains {
            $0.frameAutosaveName == "QueBit.MainWindow" && $0.isVisible && !$0.isMiniaturized
        }
        // During initial onAppear the window may not have finished marking itself visible yet.
        session.isInBackground = NSApp.isHidden || (!visibleMain && NSApp.windows.contains { $0.frameAutosaveName == "QueBit.MainWindow" && $0.isMiniaturized })
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !matching.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in matching {
                if let url = await Self.loadURL(from: provider) { urls.append(url) }
            }
            if !urls.isEmpty { model.open(urls: urls) }
        }
        return true
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                cont.resume(returning: url)
            }
        }
    }
}

extension StatusFilter {
    /// Sidebar names use their own keys ("filter.*"): in Russian a filter is plural
    /// ("Загружаются") while the same English word as a torrent state is singular ("Загрузка").
    var titleResource: LocalizedStringResource {
        switch self {
        case .all: LocalizedStringResource("filter.all", defaultValue: "All")
        case .downloading: LocalizedStringResource("filter.downloading", defaultValue: "Downloading")
        case .seeding: LocalizedStringResource("filter.seeding", defaultValue: "Seeding")
        case .completed: LocalizedStringResource("filter.completed", defaultValue: "Completed")
        case .stopped: LocalizedStringResource("filter.stopped", defaultValue: "Stopped")
        case .active: LocalizedStringResource("filter.active", defaultValue: "Active")
        case .inactive: LocalizedStringResource("filter.inactive", defaultValue: "Inactive")
        case .stalled: LocalizedStringResource("filter.stalled", defaultValue: "Stalled")
        case .checking: LocalizedStringResource("filter.checking", defaultValue: "Checking")
        case .moving: LocalizedStringResource("filter.moving", defaultValue: "Moving")
        case .errored: LocalizedStringResource("filter.errored", defaultValue: "Errored")
        }
    }
}

/// 1-pt divider that can be dragged to resize the details panel. A normal SwiftUI view, so it starts
/// below the toolbar (an AppKit split view divider runs under it).
/// `.horizontal`: vertical line, `value` is the panel width in points (panel on the right).
/// `.vertical`: horizontal line, `value` is the panel height as a fraction (panel at the bottom);
/// `pointsPerUnit` converts the drag distance into that fraction.
struct ResizeHandle: View {
    let axis: Axis
    @Binding var value: Double
    let range: ClosedRange<Double>
    var pointsPerUnit: Double = 1
    @State private var start: Double?
    @State private var hovering = false

    var body: some View {
        let horizontal = axis == .horizontal
        Rectangle()
            .fill(.separator)
            .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            .frame(maxWidth: horizontal ? nil : .infinity, maxHeight: horizontal ? .infinity : nil)
            .overlay {
                Color.clear
                    .frame(width: horizontal ? 9 : nil, height: horizontal ? nil : 9)
                    .contentShape(.rect)
                    .onHover { inside in
                        guard inside != hovering else { return }
                        hovering = inside
                        if inside { (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
                    }
                    .onDisappear {
                        if hovering { hovering = false; NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let base = start ?? value
                                if start == nil { start = value }
                                // Dragging toward the panel (left / up) makes it bigger.
                                let delta = (horizontal ? drag.translation.width : drag.translation.height) / pointsPerUnit
                                value = min(max(base - delta, range.lowerBound), range.upperBound)
                            }
                            .onEnded { _ in start = nil }
                    )
            }
            .accessibilityHidden(true)
    }
}
