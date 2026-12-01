import Foundation
import Security

/// A saved connection. The password is *not* part of it — it lives in the Keychain.
public struct ServerConfig: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    /// e.g. `http://nas.local:8888` (a path prefix behind a reverse proxy is allowed).
    public var url: URL
    public var username: String
    public var trustSelfSigned: Bool
    public var connectOnLaunch: Bool
    /// Polling interval in seconds; `nil` = use the server's `refresh_interval`.
    public var refreshInterval: Double?
    /// Server folders reachable from this Mac (local or network volumes), e.g. /downloads and /media.
    /// `nil` in configs saved before several were supported: then `legacyLocalAccess` holds the only one.
    private var savedLocalFolders: [LocalAccess]?
    private var legacyLocalAccess: LocalAccess?
    /// Server type; `nil` in configs saved before Transmission support = qBittorrent.
    public var backendKind: BackendKind?

    private enum CodingKeys: String, CodingKey {
        case id, name, url, username, trustSelfSigned, connectOnLaunch, refreshInterval, backendKind
        case savedLocalFolders = "localFolders"
        case legacyLocalAccess = "localAccess"
    }

    /// All folder mappings (old configs: their single one).
    public var localFolders: [LocalAccess] {
        get { savedLocalFolders ?? legacyLocalAccess.map { [$0] } ?? [] }
        set { savedLocalFolders = newValue; legacyLocalAccess = nil }
    }

    public var hasLocalFolders: Bool { !localFolders.isEmpty }

    /// The mapping that covers a server path: the most specific one when they nest (/data and /data/movies).
    public func localFolder(for serverPath: String) -> LocalAccess? {
        localFolders.filter { $0.relativeComponents(of: serverPath) != nil }
            .max { $0.remotePath.split(separator: "/").count < $1.remotePath.split(separator: "/").count }
    }

    public var kind: BackendKind {
        get { backendKind ?? .qBittorrent }
        set { backendKind = newValue }
    }

    public init(id: UUID = UUID(), name: String, url: URL, username: String,
                trustSelfSigned: Bool = false, connectOnLaunch: Bool = true, refreshInterval: Double? = nil) {
        self.id = id; self.name = name; self.url = url; self.username = username
        self.trustSelfSigned = trustSelfSigned; self.connectOnLaunch = connectOnLaunch
        self.refreshInterval = refreshInterval
    }

    public var isPlainHTTP: Bool { url.scheme?.lowercased() == "http" }

    /// Parses user input like `nas.local:8888` or `http://nas:8888/qbt/`.
    public static func normalizedURL(from input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard var c = URLComponents(string: s),
              let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host, !host.isEmpty else { return nil }
        c.scheme = scheme
        if c.path.isEmpty || !c.path.hasSuffix("/") { c.path += "/" }
        c.query = nil
        c.fragment = nil
        return c.url
    }
}

/// Persists the server list as JSON in Application Support.
/// Maps a folder on the server to a folder on this Mac, e.g. `/downloads` → `/Volumes/downloads`.
/// The Mac side is a security-scoped bookmark: it survives sandbox restarts and, for a network
/// volume, macOS mounts it again when the bookmark is resolved.
public struct LocalAccess: Sendable, Hashable, Codable {
    /// Absolute folder on the server, as qBittorrent reports paths.
    public var remotePath: String
    /// Security-scoped bookmark of the matching folder on this Mac.
    public var bookmark: Data
    /// Path shown in settings ("/Volumes/downloads"); informational only.
    public var displayPath: String

    public init(remotePath: String, bookmark: Data, displayPath: String) {
        self.remotePath = remotePath
        self.bookmark = bookmark
        self.displayPath = displayPath
    }

    /// Path components below `remotePath` for a server path, or `nil` if it lies elsewhere.
    /// `/downloads/linux/a.iso` with remote `/downloads` → `["linux", "a.iso"]`.
    public func relativeComponents(of serverPath: String) -> [String]? {
        Self.relativeComponents(of: serverPath, under: remotePath)
    }

    public static func relativeComponents(of path: String, under root: String) -> [String]? {
        let rootParts = root.split(separator: "/", omittingEmptySubsequences: true)
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
        return parts.dropFirst(rootParts.count).map(String.init)
    }

    /// The server path for components below `remotePath`: `/downloads` + ["movies", "2026"] → `/downloads/movies/2026`.
    public func serverPath(components: [String]) -> String {
        Self.serverPath(root: remotePath, components: components)
    }

    public static func serverPath(root: String, components: [String]) -> String {
        var path = root
        while path.hasSuffix("/") { path.removeLast() }
        for c in components { path += "/" + c }
        return path.isEmpty ? "/" : path
    }
}

public struct ServerConfigStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = URL.applicationSupportDirectory.appending(path: "QueBit", directoryHint: .isDirectory)
            self.fileURL = dir.appending(path: "servers.json")
        }
    }

    public func load() -> [ServerConfig] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([ServerConfig].self, from: data)) ?? []
    }

    public func save(_ servers: [ServerConfig]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(servers).write(to: fileURL, options: .atomic)
    }
}

/// Where server passwords live.
public protocol PasswordStore: Sendable {
    func password(for id: UUID) -> String?
    func setPassword(_ password: String, for id: UUID) throws
    func deletePassword(for id: UUID)
}

/// Debug-only store: a 0600 JSON file. Ad-hoc signed debug builds get a new code signature on every
/// build, and the Keychain then asks for access again each time. Never use in release builds.
public struct PlainFilePasswordStore: PasswordStore {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? URL.applicationSupportDirectory
            .appending(path: "QueBit", directoryHint: .isDirectory)
            .appending(path: "debug-passwords.json")
    }

    private func load() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private func save(_ all: [String: String]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func password(for id: UUID) -> String? { load()[id.uuidString] }

    public func setPassword(_ password: String, for id: UUID) throws {
        var all = load()
        all[id.uuidString] = password
        try save(all)
    }

    public func deletePassword(for id: UUID) {
        var all = load()
        all[id.uuidString] = nil
        try? save(all)
    }
}

/// Generic-password Keychain storage for server passwords, keyed by server id.
public struct KeychainStore: PasswordStore {
    public let service: String

    public init(service: String = "app.quebit.server-password") { self.service = service }

    public func password(for id: UUID) -> String? {
        var query = baseQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setPassword(_ password: String, for id: UUID) throws {
        let data = Data(password.utf8)
        let status = SecItemUpdate(baseQuery(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(id)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func deletePassword(for id: UUID) {
        SecItemDelete(baseQuery(id) as CFDictionary)
    }

    private func baseQuery(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }
}

public struct KeychainError: Error, Sendable, Equatable {
    public let status: OSStatus
}
