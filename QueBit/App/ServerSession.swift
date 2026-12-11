import SwiftUI
import QueBitCore

/// Live state of one server: polling loop, mirrored data and commands.
@Observable
final class ServerSession: Identifiable {
    enum Status: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)

        var isConnected: Bool { self == .connected }
    }

    private(set) var config: ServerConfig
    var id: UUID { config.id }
    /// qBittorrent or Transmission, behind one protocol.
    private(set) var client: any TorrentBackend

    private(set) var store = MainDataStore()
    /// Monotonic counter incremented whenever `store` is replaced, used to cache derived UI state.
    private(set) var storeVersion = 0
    private(set) var status: Status = .disconnected
    private(set) var appVersion: String?
    /// Last ~2 minutes of total speeds for the sidebar graph.
    private(set) var speedHistory: [SpeedSample] = []

    /// What this server supports; the UI hides the rest.
    private(set) var capabilities: BackendCapabilities = []
    /// Last failed command, shown as an alert by the main window.
    var commandError: String?

    /// Lowered polling rate when no window is visible (menu bar only).
    var isInBackground = false {
        didSet { if oldValue != isInBackground && !isInBackground { refreshNow() } }
    }

    /// Called on the main actor after each successful sync.
    @ObservationIgnored var onSync: ((ServerSession, MainDataStore.Change) -> Void)?

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var failures = 0

    @ObservationIgnored private var lastCacheSave = Date.distantPast

    init(config: ServerConfig, password: String) {
        self.config = config
        if Demo.isOn {
            self.client = BackendFactory.make(config, password: password, transport: Demo.transport(for: config))
        } else {
            self.client = BackendFactory.make(config, password: password)
            if let cached = ListCache.load(config.id) { store = cached }
        }
    }

    /// Saves the list for an instant start next time; at most every 30 s unless forced.
    func saveCache(force: Bool = false) {
        guard !Demo.isOn, store.rid > 0, force || Date.now.timeIntervalSince(lastCacheSave) > 30 else { return }
        lastCacheSave = .now
        ListCache.save(store.snapshot, for: config.id)
    }

    var torrents: Dictionary<String, Torrent>.Values { store.torrents.values }

    var kind: BackendKind { config.kind }

    /// "qBittorrent 5.0.0" / "Transmission 4.1.3"
    var versionLabel: String? {
        appVersion.map { "\(config.kind.displayName) \($0.trimmingCharacters(in: CharacterSet(charactersIn: "v")))" }
    }

    // MARK: Lifecycle

    func connect() {
        guard pollTask == nil else { return }
        status = .connecting
        pollTask = Task { [weak self] in await self?.pollLoop() }
    }

    func disconnect() {
        pollTask?.cancel()
        pollTask = nil
        sleepTask?.cancel()
        sleepTask = nil
        status = .disconnected
        let client = self.client
        Task { await client.logout() }
    }

    /// Replaces credentials/URL and reconnects.
    func reconfigure(_ config: ServerConfig, password: String) {
        let wasRunning = pollTask != nil
        disconnect()
        self.config = config
        client = BackendFactory.make(config, password: password)
        store = MainDataStore()
        storeVersion &+= 1
        ListCache.remove(config.id)
        appVersion = nil
        capabilities = []
        if wasRunning || config.connectOnLaunch { connect() }
    }

    /// Applies settings that don't need a new connection (name, refresh rate, file access).
    func update(_ config: ServerConfig) {
        self.config = config
    }

    /// Skips the current wait and syncs immediately.
    func refreshNow() {
        sleepTask?.cancel()
    }

    private var pollInterval: Duration {
        if failures > 0 {
            return .seconds(min(30, 2 << min(failures, 4)))   // 4, 8, 16, 30 s
        }
        if isInBackground { return .seconds(10) }
        if let custom = config.refreshInterval { return .milliseconds(Int(custom * 1000)) }
        return .milliseconds(max(500, store.serverState.refreshInterval))
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            var waitForUser = false
            var wait: Duration?
            do {
                if appVersion == nil {
                    appVersion = try await client.serverVersion()
                    capabilities = await client.capabilities()
                }
                let (next, change) = try await client.sync(store)
                guard !Task.isCancelled else { return }
                store = next
                storeVersion &+= 1
                speedHistory.append(SpeedSample(download: next.serverState.downloadSpeed, upload: next.serverState.uploadSpeed))
                if speedHistory.count > 80 { speedHistory.removeFirst(speedHistory.count - 80) }
                status = .connected
                failures = 0
                onSync?(self, change)
                saveCache()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                status = .failed(userMessage(for: error))
                // Every failed login counts towards qBittorrent's IP ban. A wrong password is never retried on its
                // own: the next try comes from new settings (reconfigure) or refreshNow(). A ban is waited out.
                switch error as? QBitError {
                case .invalidCredentials?: waitForUser = true
                case .banned?: wait = .seconds(60)
                default: break
                }
            }
            await sleep(waitForUser ? nil : wait ?? pollInterval)
        }
    }

    /// Waits for `duration`, or with nil until refreshNow() or disconnect().
    private func sleep(_ duration: Duration?) async {
        guard !Task.isCancelled else { return }
        let sleeper = Task {
            if let duration {
                try? await Task.sleep(for: duration)
            } else {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(3600)) }
                    catch { return }
                }
            }
        }
        sleepTask = sleeper
        defer {
            if sleepTask == sleeper { sleepTask = nil }
            sleeper.cancel()
        }
        await withTaskCancellationHandler {
            await sleeper.value
        } onCancel: {
            sleeper.cancel()
        }
    }

    // MARK: Commands

    /// Runs a command, reports failures, and syncs right after so the UI catches up quickly.
    func perform(_ operation: @escaping @Sendable (any TorrentBackend) async throws -> Void) {
        let client = self.client
        Task {
            do {
                try await operation(client)
            } catch is CancellationError {
            } catch {
                commandError = userMessage(for: error)
            }
            refreshNow()
        }
    }

    /// Async variant for sheets that need to wait for the result.
    func run(_ operation: @Sendable (any TorrentBackend) async throws -> Void) async throws {
        try await operation(client)
        refreshNow()
    }

    /// True while the list comes from the cache and hasn't been refreshed by the server yet.
    var isShowingCachedList: Bool { store.rid == 0 && !store.torrents.isEmpty }

    func torrents(for hashes: Set<String>) -> [Torrent] {
        hashes.compactMap { store.torrents[$0] }
    }
}

/// Last known torrent list per server, in Application Support (inside the sandbox container).
enum ListCache {
    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "QueBit/ListCache", directoryHint: .isDirectory)
    }
    private static func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    static func load(_ id: UUID) -> MainDataStore? {
        guard let data = try? Data(contentsOf: file(id)),
              let snapshot = try? JSONDecoder().decode(MainDataStore.Snapshot.self, from: data) else { return nil }
        return MainDataStore(snapshot: snapshot)
    }

    static func save(_ snapshot: MainDataStore.Snapshot, for id: UUID) {
        let url = file(id)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        }
    }

    static func saveNow(_ snapshot: MainDataStore.Snapshot, for id: UUID) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(snapshot).write(to: file(id), options: .atomic)
    }

    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }
}
