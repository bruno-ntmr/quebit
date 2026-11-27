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
    @ObservationIgnored private var wakeUp: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var waitGeneration = 0

    init(config: ServerConfig, password: String) {
        self.config = config
        self.client = BackendFactory.make(config, password: password)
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
        wakeUp?.resume()
        wakeUp = nil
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
        guard let pending = wakeUp else { return }
        wakeUp = nil
        pending.resume()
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
            do {
                if appVersion == nil {
                    appVersion = try await client.serverVersion()
                    capabilities = await client.capabilities()
                }
                let (next, change) = try await client.sync(store)
                guard !Task.isCancelled else { return }
                store = next
                speedHistory.append(SpeedSample(download: next.serverState.downloadSpeed, upload: next.serverState.uploadSpeed))
                if speedHistory.count > 80 { speedHistory.removeFirst(speedHistory.count - 80) }
                status = .connected
                failures = 0
                onSync?(self, change)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                status = .failed(userMessage(for: error))
            }
            await sleep(pollInterval)
        }
    }

    private func sleep(_ duration: Duration) async {
        waitGeneration += 1
        let generation = waitGeneration
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            wakeUp = cont
            Task { [weak self] in
                try? await Task.sleep(for: duration)
                self?.finishWait(generation)
            }
        }
    }

    /// Resumes only the wait that started this timer, never a later one.
    private func finishWait(_ generation: Int) {
        guard generation == waitGeneration, let pending = wakeUp else { return }
        wakeUp = nil
        pending.resume()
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

    func torrents(for hashes: Set<String>) -> [Torrent] {
        hashes.compactMap { store.torrents[$0] }
    }
}
