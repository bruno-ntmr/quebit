import SwiftUI
import QueBitCore

/// A torrent together with the server it lives on. The same torrent can sit on two servers,
/// so rows are identified by "server/hash".
nonisolated struct ServerTorrent: Identifiable, Hashable, Sendable {
    let serverID: UUID
    let serverName: String
    let torrent: Torrent
    var id: String { "\(serverID.uuidString)/\(torrent.hash)" }
}

enum AllServersFilter: Hashable {
    case status(StatusFilter)
    case server(UUID)
}

/// One list for every server: overview, start/stop, open and delete across servers.
/// Details, file selection and server-specific options stay in the single-server view (double-click).
struct AllServersContent: View {
    @Environment(AppModel.self) private var model
    @State private var filter: AllServersFilter = .status(.all)
    @State private var search = ""
    @State private var selection = Set<String>()
    @State private var sortOrder = [KeyPathComparator(\ServerTorrent.torrent.addedSortKey, order: .reverse)]
    @State private var deleting: [String]?
    @AppStorage(SettingsKey.isoDates) private var isoDates = false

    private static let statuses: [StatusFilter] = [.all, .downloading, .seeding, .completed, .stopped, .active, .errored]

    private var sessions: [ServerSession] {
        model.servers.compactMap { model.sessions[$0.id] }
    }

    private var allRows: [ServerTorrent] {
        sessions.flatMap { s in s.torrents.map { ServerTorrent(serverID: s.id, serverName: s.config.name, torrent: $0) } }
    }

    private func filteredRows(from all: [ServerTorrent]) -> [ServerTorrent] {
        let words = search.split(separator: " ").map(String.init)
        return all.filter { row in
            switch filter {
            case .status(let s): guard s.matches(row.torrent) else { return false }
            case .server(let id): guard row.serverID == id else { return false }
            }
            return words.allSatisfy { row.torrent.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        .sorted { a, b in
            for c in sortOrder {
                switch c.compare(a, b) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: continue
                }
            }
            return a.id < b.id
        }
    }

    var body: some View {
        let all = allRows
        let rows = filteredRows(from: all)
        NavigationSplitView {
            sidebar(all)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            table(rows)
                .safeAreaInset(edge: .bottom, spacing: 0) { statusBar(shown: rows.count) }
        }
        .navigationTitle(Text("All Servers"))
        .toolbar(removing: .title)
        .searchable(text: $search, placement: .toolbar, prompt: Text("Filter by name"))
        .toolbar { toolbar }
        .onAppear {
            for s in sessions { s.connect() }
            updateBackgroundState()
        }
        .onDisappear {
            for s in sessions where s.id != model.selectedServerID { s.isInBackground = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            for s in sessions { s.isInBackground = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in updateBackgroundState() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in updateBackgroundState() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in updateBackgroundState() }
        .onChange(of: model.pendingAdd, initial: true) { _, pending in
            // Adding needs a target server: hand over to the selected one.
            if pending != nil { model.showAllServers = false }
        }
        .onChange(of: selection) { _, new in
            if new.count == 1, let g = groups(new).first, let t = g.actions.torrents.first {
                OpenWithCache.shared.prefetch(t, config: g.session.config)
            }
        }
        .onChange(of: all.count) { _, _ in
            selection.formIntersection(all.map(\.id))
        }
        .confirmationDialog(deleting.map { $0.count == 1 ? Text("Delete Torrent?") : Text("Delete \($0.count) Torrents?") } ?? Text(""),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete") { delete(deleting ?? [], files: false) }
            Button("Delete with Files", role: .destructive) { delete(deleting ?? [], files: true) }
        } message: {
            Text("Deleting files from disk cannot be undone.")
        }
    }

    // MARK: Sidebar

    private func sidebar(_ all: [ServerTorrent]) -> some View {
        var counts: [StatusFilter: Int] = [:]
        for row in all {
            for s in Self.statuses where s.matches(row.torrent) { counts[s, default: 0] += 1 }
        }
        return List(selection: Binding(get: { filter }, set: { if let v = $0 { filter = v } })) {
            Section("Status") {
                ForEach(Self.statuses, id: \.self) { status in
                    let count = counts[status] ?? 0
                    Label { Text(status.titleResource) } icon: { SymbolIcon(status.symbol) }
                        .badge(count)
                        .opacity(count == 0 ? 0.45 : 1)
                        .tag(AllServersFilter.status(status))
                }
            }
            Section("Servers") {
                ForEach(sessions) { s in
                    HStack(spacing: 8) {
                        Circle().fill(Self.color(s.status)).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: s.config.name).lineLimit(1)
                            Text(verbatim: "↓ \(Fmt.speed(s.store.serverState.downloadSpeed, showZero: true))  ↑ \(Fmt.speed(s.store.serverState.uploadSpeed, showZero: true))")
                                .numeric(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .badge(s.store.torrents.count)
                    .tag(AllServersFilter.server(s.id))
                    .contextMenu {
                        Button("Open This Server") { model.select(s.id) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    static func color(_ status: ServerSession.Status) -> Color {
        switch status {
        case .connected: Color("StatusSeeding")
        case .connecting: Color("StatusStalled")
        case .disconnected: Color("StatusStopped")
        case .failed: Color("StatusError")
        }
    }

    // MARK: Table

    private func table(_ rows: [ServerTorrent]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Server", value: \.serverName) { (r: ServerTorrent) in
                Text(verbatim: r.serverName).lineLimit(1).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 140)

            TableColumn("Name", value: \.torrent.name) { (r: ServerTorrent) in
                NameCell(torrent: r.torrent)
            }
            .width(min: 180, ideal: 280)

            TableColumn("Size", value: \.torrent.size) { (r: ServerTorrent) in
                Text(Fmt.bytes(r.torrent.size)).numeric()
            }
            .width(min: 56, ideal: 68)
            .alignment(.trailing)

            TableColumn("Progress", value: \.torrent.progress) { (r: ServerTorrent) in
                ProgressCell(torrent: r.torrent)
            }
            .width(min: 90, ideal: 120)

            TableColumn("Status", value: \.torrent.statusSortKey) { (r: ServerTorrent) in
                StatusCell(torrent: r.torrent)
            }
            .width(min: 80, ideal: 110)

            TableColumn("Down Speed", value: \.torrent.downloadSpeed) { (r: ServerTorrent) in
                Text(Fmt.speed(r.torrent.downloadSpeed)).numeric(weight: .semibold).tint(unlessSelected: Color.download)
            }
            .width(min: 56, ideal: 72)
            .alignment(.trailing)

            TableColumn("Up Speed", value: \.torrent.uploadSpeed) { (r: ServerTorrent) in
                Text(Fmt.speed(r.torrent.uploadSpeed)).numeric().tint(unlessSelected: Color("StatusSeeding"))
            }
            .width(min: 56, ideal: 72)
            .alignment(.trailing)

            TableColumn("ETA", value: \.torrent.etaSortKey) { (r: ServerTorrent) in
                Text(r.torrent.state.isDownloading && !r.torrent.state.isStopped ? Fmt.eta(r.torrent.eta) : "").numeric()
            }
            .width(min: 44, ideal: 56)
            .alignment(.trailing)

            TableColumn("Ratio", value: \.torrent.ratio) { (r: ServerTorrent) in
                Text(Fmt.ratio(r.torrent.ratio)).numeric()
            }
            .width(min: 40, ideal: 48)
            .alignment(.trailing)

            TableColumn("Added On", value: \.torrent.addedSortKey) { (r: ServerTorrent) in
                Text(Fmt.shortDate(r.torrent.addedOn)).numeric().foregroundStyle(.secondary).id(isoDates)
            }
            .width(min: 106, ideal: 118)
        }
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty { contextMenu(ids) }
        } primaryAction: { ids in
            if let id = ids.first { openInServer(id) }
        }
        .onDeleteCommand { if !selection.isEmpty { deleting = Array(selection) } }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView("No Torrents", systemImage: "tray", description: Text("Nothing matches this filter."))
            }
        }
    }

    @ViewBuilder private func contextMenu(_ ids: Set<String>) -> some View {
        let groups = groups(ids)
        let torrents = groups.flatMap { $0.actions.torrents }
        if groups.count == 1, let g = groups.first, torrents.count == 1 {
            Button("Show in Server") { openInServer(ids.first!) }
            if torrents[0].progress >= 1 {
                Button { g.actions.openContent() } label: { SymbolLabel("Open", .open) }
                if g.session.config.hasLocalFolders {
                    OpenWithMenu(torrent: torrents[0], config: g.session.config)
                }
            }
            Button { g.actions.revealInFinder() } label: { SymbolLabel("Show in Finder", .reveal) }
            Divider()
        }
        Button { groups.forEach { $0.actions.start() } } label: { SymbolLabel("Start", .start) }
            .disabled(!groups.contains { $0.actions.canStart })
        Button { groups.forEach { $0.actions.stop() } } label: { SymbolLabel("Stop", .stop) }
            .disabled(!groups.contains { $0.actions.canStop })
        Button("Force Recheck") { groups.forEach { $0.actions.recheck() } }
        Button("Force Reannounce") { groups.forEach { $0.actions.reannounce() } }
        Divider()
        Button("Copy Name") { copy(torrents.map(\.name)) }
        Button("Copy Magnet Link") { copy(torrents.map(\.magnetURI).filter { !$0.isEmpty }) }
        Divider()
        Button(role: .destructive) { deleting = Array(ids) } label: { SymbolLabel("Delete…", .delete) }
    }

    // MARK: Toolbar & status bar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                Section("Servers") {
                    ForEach(model.servers) { server in
                        Button { model.select(server.id) } label: { Text(verbatim: server.name) }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    SymbolIcon(.server)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("All Servers").font(.callout.weight(.semibold))
                        Text("\(sessions.count { $0.status.isConnected }) of \(sessions.count) connected")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }
            .menuIndicator(.hidden)
        }
        ToolbarItemGroup {
            let groups = groups(selection)
            Button { groups.forEach { $0.actions.start() } } label: { SymbolLabel("Start", .start) }
                .disabled(!groups.contains { $0.actions.canStart })
            Button { groups.forEach { $0.actions.stop() } } label: { SymbolLabel("Stop", .stop) }
                .disabled(!groups.contains { $0.actions.canStop })
            Button { deleting = Array(selection) } label: { SymbolLabel("Delete", .delete) }
                .disabled(selection.isEmpty)
        }
    }

    private func statusBar(shown: Int) -> some View {
        let down = sessions.reduce(Int64(0)) { $0 + $1.store.serverState.downloadSpeed }
        let up = sessions.reduce(Int64(0)) { $0 + $1.store.serverState.uploadSpeed }
        return HStack(spacing: 16) {
            Label(Fmt.speed(down, showZero: true), systemImage: "arrow.down").foregroundStyle(Color.download)
            Label(Fmt.speed(up, showZero: true), systemImage: "arrow.up").foregroundStyle(Color("StatusSeeding"))
            Spacer()
            Text("\(shown) torrents")
        }
        .labelStyle(.titleAndIcon)
        .numeric(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Routing

    private struct Group {
        let session: ServerSession
        let actions: TorrentActions
    }

    /// Splits composite ids by server so each command goes to the right backend.
    private func groups(_ ids: Set<String>) -> [Group] {
        var byServer: [UUID: Set<String>] = [:]
        for id in ids {
            let parts = id.split(separator: "/", maxSplits: 1)
            guard parts.count == 2, let server = UUID(uuidString: String(parts[0])) else { continue }
            byServer[server, default: []].insert(String(parts[1]))
        }
        return byServer.compactMap { server, hashes in
            model.sessions[server].map { Group(session: $0, actions: TorrentActions(session: $0, hashes: hashes, present: { _ in })) }
        }
    }

    private func delete(_ ids: [String], files: Bool) {
        for g in groups(Set(ids)) {
            let hashes = Array(g.actions.hashes)
            g.session.perform { try await $0.delete(hashes, deleteFiles: files) }
        }
        selection.subtract(ids)
        deleting = nil
    }

    private func openInServer(_ id: String) {
        guard let g = groups([id]).first, let hash = g.actions.hashes.first else { return }
        model.select(g.session.id)
        model.reveal = (g.session.id, hash)
    }

    private func updateBackgroundState() {
        let bg = NSApp.isHidden || NSApp.windows.contains { $0.frameAutosaveName == "QueBit.MainWindow" && $0.isMiniaturized }
        for s in sessions { s.isInBackground = bg }
    }

    private func copy(_ values: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(values.joined(separator: "\n"), forType: .string)
    }
}
