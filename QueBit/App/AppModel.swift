import SwiftUI
import QueBitCore

/// App-wide state: saved servers, their live sessions and the active one.
@Observable
final class AppModel {
    private(set) var servers: [ServerConfig] = []
    private(set) var sessions: [UUID: ServerSession] = [:]

    var selectedServerID: UUID? {
        didSet { if !Demo.isOn { UserDefaults.standard.set(selectedServerID?.uuidString, forKey: SettingsKey.selectedServer) } }
    }

    /// Links/files opened from Finder or the browser, waiting for the Add sheet.
    var pendingAdd: PendingAdd?

    /// A torrent to select in the main window (from a notification click).
    var reveal: (server: UUID, hash: String)?

    /// Visible columns, order and widths of the torrent table. Shared by the table (header menu,
    /// drag to reorder/resize) and View › Columns, and kept across launches.
    var columns = TorrentColumns.load() {
        didSet { TorrentColumns.save(columns) }
    }

    @ObservationIgnored private let configStore = ServerConfigStore()
    /// Debug builds keep passwords in a plain file (see `PlainFilePasswordStore`), release builds in the Keychain.
    #if DEBUG
    @ObservationIgnored private let keychain: any PasswordStore = PlainFilePasswordStore()
    #else
    @ObservationIgnored private let keychain: any PasswordStore = KeychainStore()
    #endif
    @ObservationIgnored let notifier = Notifier()

    init() {
        if Demo.isOn {
            // Made-up servers, nothing read from or written to the user's settings.
            servers = Demo.servers
            showAllServers = false
            for config in servers { makeSession(config) }
            selectedServerID = servers.first?.id
            for session in sessions.values { session.connect() }
            return
        }
        servers = configStore.load()
        for config in servers { makeSession(config) }
        let saved = UserDefaults.standard.string(forKey: SettingsKey.selectedServer).flatMap(UUID.init)
        selectedServerID = servers.first { $0.id == saved }?.id ?? servers.first?.id
        for session in sessions.values where session.config.connectOnLaunch { session.connect() }
        selectedSession?.connect()
        notifier.onAction = { [weak self] server, hash, action in self?.handleNotification(server: server, hash: hash, action: action) }
    }

    private func handleNotification(server: UUID, hash: String, action: Notifier.Action) {
        guard let session = sessions[server] else { return }
        if selectedServerID != server { select(server) }
        reveal = (server, hash)
        guard action != .show, let torrent = session.store.torrents[hash] else { return }
        let config = session.config
        Task {
            do {
                if action == .open { try await LocalFiles.open(torrent, config: config) }
                else { try await LocalFiles.revealInFinder([torrent], config: config) }
            } catch {
                session.commandError = error.localizedDescription
            }
        }
    }

    /// One merged list of every server's torrents instead of a single server.
    var showAllServers = UserDefaults.standard.bool(forKey: SettingsKey.allServers) {
        didSet { if !Demo.isOn { UserDefaults.standard.set(showAllServers, forKey: SettingsKey.allServers) } }
    }

    var canShowAllServers: Bool { servers.count > 1 }

    var selectedSession: ServerSession? {
        selectedServerID.flatMap { sessions[$0] }
    }

    func select(_ id: UUID) {
        showAllServers = false
        selectedServerID = id
        sessions[id]?.connect()
    }

    // MARK: Server management

    func password(for id: UUID) -> String {
        if let stored = keychain.password(for: id) { return stored }
        #if DEBUG
        // One-time move of passwords saved by earlier builds into the debug file store.
        if let legacy = KeychainStore().password(for: id) {
            try? keychain.setPassword(legacy, for: id)
            return legacy
        }
        #endif
        return ""
    }

    func addServer(_ config: ServerConfig, password: String) throws {
        if !Demo.isOn { try keychain.setPassword(password, for: config.id) }
        servers.append(config)
        try persist()
        makeSession(config).connect()
        if selectedServerID == nil { selectedServerID = config.id }
    }

    func updateServer(_ config: ServerConfig, password: String) throws {
        guard let index = servers.firstIndex(where: { $0.id == config.id }) else { return }
        let old = servers[index]
        let passwordChanged = self.password(for: config.id) != password
        if passwordChanged, !Demo.isOn { try keychain.setPassword(password, for: config.id) }
        servers[index] = config
        try persist()
        // Settings apply as you type: reconnect only when something that affects the connection changed.
        let connectionChanged = passwordChanged || old.url != config.url || old.username != config.username
            || old.kind != config.kind
            || old.trustSelfSigned != config.trustSelfSigned
        if connectionChanged {
            sessions[config.id]?.reconfigure(config, password: password)
        } else {
            sessions[config.id]?.update(config)
        }
    }

    /// Saves the server list — never in demo mode, whose made-up servers would replace the user's.
    private func persist() throws {
        guard !Demo.isOn else { return }
        try configStore.save(servers)
    }

    /// Called when the app quits: writes every list synchronously.
    func saveCaches() {
        guard !Demo.isOn else { return }
        for session in sessions.values where session.store.rid > 0 {
            ListCache.saveNow(session.store.snapshot, for: session.id)
        }
    }

    func removeServer(_ id: UUID) throws {
        if !Demo.isOn { ListCache.remove(id) }
        sessions[id]?.disconnect()
        sessions[id] = nil
        servers.removeAll { $0.id == id }
        if !Demo.isOn { keychain.deletePassword(for: id) }
        try persist()
        if selectedServerID == id { selectedServerID = servers.first?.id }
        DockProgress.update(Array(sessions.values))
    }

    /// Logs in with the given values without saving anything. Returns e.g. "qBittorrent 5.0.0".
    static func testConnection(kind: BackendKind, url: URL, username: String, password: String, trustSelfSigned: Bool) async throws -> String {
        var config = ServerConfig(name: "", url: url, username: username, trustSelfSigned: trustSelfSigned)
        config.kind = kind
        let client = BackendFactory.make(config, password: password)
        try await client.login()
        let version = try await client.serverVersion()
        await client.logout()
        return "\(kind.displayName) \(version.trimmingCharacters(in: CharacterSet(charactersIn: "v")))"
    }

    @discardableResult
    private func makeSession(_ config: ServerConfig) -> ServerSession {
        let session = ServerSession(config: config, password: Demo.isOn ? "demo" : password(for: config.id))
        session.onSync = { [notifier, weak self] session, change in
            notifier.handle(change, server: session.config)
            if let self { DockProgress.update(Array(self.sessions.values)) }
        }
        sessions[config.id] = session
        return session
    }

    // MARK: Opening links and files

    func open(urls: [URL]) {
        var links: [String] = []
        var files: [URL] = []
        for url in urls {
            if url.scheme?.lowercased() == "magnet" { links.append(url.absoluteString) }
            else if url.isFileURL, url.pathExtension.lowercased() == "torrent" { files.append(url) }
        }
        guard !links.isEmpty || !files.isEmpty else { return }
        if var existing = pendingAdd {
            existing.links.append(contentsOf: links)
            existing.files.append(contentsOf: files)
            pendingAdd = existing
        } else {
            pendingAdd = PendingAdd(links: links, files: files)
        }
    }
}

struct PendingAdd: Identifiable, Equatable {
    let id = UUID()
    var links: [String]
    var files: [URL]
}

/// Optional columns of the torrent table ("name" is always shown).
enum TorrentColumns {
    struct Column: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let hiddenByDefault: Bool
    }

    static let all: [Column] = [
        .init(id: "size", title: "Size", hiddenByDefault: false),
        .init(id: "progress", title: "Progress", hiddenByDefault: false),
        .init(id: "status", title: "Status", hiddenByDefault: false),
        .init(id: "dlspeed", title: "Down Speed", hiddenByDefault: false),
        .init(id: "upspeed", title: "Up Speed", hiddenByDefault: false),
        .init(id: "eta", title: "ETA", hiddenByDefault: false),
        .init(id: "downloaded", title: "Downloaded", hiddenByDefault: true),
        .init(id: "seeds", title: "Seeds", hiddenByDefault: false),
        .init(id: "peers", title: "Peers", hiddenByDefault: false),
        .init(id: "uploaded", title: "Uploaded", hiddenByDefault: false),
        .init(id: "ratio", title: "Ratio", hiddenByDefault: false),
        .init(id: "category", title: "Category", hiddenByDefault: false),
        .init(id: "tags", title: "Tags", hiddenByDefault: true),
        .init(id: "added", title: "Added On", hiddenByDefault: false),
        .init(id: "completed", title: "Completed On", hiddenByDefault: true),
        .init(id: "savePath", title: "Save Path", hiddenByDefault: true),
        .init(id: "queue", title: "Queue", hiddenByDefault: true),
    ]

    private static let key = "torrents.columns"

    static func load() -> TableColumnCustomization<Torrent> {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(TableColumnCustomization<Torrent>.self, from: data)
        else { return TableColumnCustomization<Torrent>() }
        return value
    }

    static func save(_ value: TableColumnCustomization<Torrent>) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func isVisible(_ column: Column, in c: TableColumnCustomization<Torrent>) -> Bool {
        switch c[visibility: column.id] {
        case .visible: true
        case .hidden: false
        default: !column.hiddenByDefault
        }
    }
}
