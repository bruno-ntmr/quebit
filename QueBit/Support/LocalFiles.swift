import AppKit
import QueBitCore

/// Opens downloaded files on this Mac through the server's `LocalAccess` mapping.
///
/// Resolving the bookmark mounts a disconnected network volume (with the password Finder saved).
/// That can block for a long time when the server is unreachable, so it runs off the main thread
/// with a timeout; the UI never waits on the network.
enum LocalFiles {
    enum Failure: LocalizedError {
        case notConfigured
        case outsideMappedFolder(String)
        case unreachable
        case timedOut
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                String(localized: "Set up file access for this server in Settings › Servers.")
            case .outsideMappedFolder(let path):
                String(localized: "\(path) is outside the folder shared with this Mac.")
            case .unreachable:
                String(localized: "The download folder on this Mac is not available. Check that the disk is connected.")
            case .timedOut:
                String(localized: "The network disk did not respond in time.")
            case .missing(let path):
                String(localized: "Not found on this Mac: \(path)")
            }
        }
    }

    /// Resolves the mapped root folder; mounts its volume if needed. Caller must stop accessing.
    static func resolveRoot(_ access: LocalAccess, timeout: Duration = .seconds(20)) async throws -> URL {
        let bookmark = access.bookmark
        return try await withThrowingTaskGroup(of: URL.self) { group in
            group.addTask {
                // Detached work: a hung mount only blocks this background thread.
                try await Task.detached(priority: .userInitiated) {
                    var stale = false
                    guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                                             relativeTo: nil, bookmarkDataIsStale: &stale)
                    else { throw Failure.unreachable }
                    return url
                }.value
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw Failure.timedOut
            }
            let url = try await group.next()!
            group.cancelAll()
            return url
        }
    }

    /// Local URL of a server path (file or folder) under the mapped folder.
    static func localURL(for serverPath: String, config: ServerConfig) async throws -> (url: URL, root: URL) {
        guard let access = config.localAccess else { throw Failure.notConfigured }
        guard let components = access.relativeComponents(of: serverPath) else {
            throw Failure.outsideMappedFolder(serverPath)
        }
        let root = try await resolveRoot(access)
        guard root.startAccessingSecurityScopedResource() else { throw Failure.unreachable }
        let url = components.reduce(root) { $0.appending(path: $1) }
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            root.stopAccessingSecurityScopedResource()
            throw Failure.missing(url.path(percentEncoded: false))
        }
        return (url, root)
    }

    /// Opens the torrent's content with the default app (a folder opens in Finder).
    static func open(_ torrent: Torrent, config: ServerConfig) async throws {
        let (url, root) = try await localURL(for: contentPath(of: torrent), config: config)
        defer { root.stopAccessingSecurityScopedResource() }
        NSWorkspace.shared.open(url)
    }

    static func revealInFinder(_ torrents: [Torrent], config: ServerConfig) async throws {
        var urls: [URL] = []
        var roots: [URL] = []
        defer { roots.forEach { $0.stopAccessingSecurityScopedResource() } }
        for t in torrents {
            let (url, root) = try await localURL(for: contentPath(of: t), config: config)
            urls.append(url)
            roots.append(root)
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// `content_path` is the file for single-file torrents and the root folder otherwise.
    static func contentPath(of t: Torrent) -> String {
        if !t.contentPath.isEmpty { return t.contentPath }
        return t.savePath.hasSuffix("/") ? t.savePath + t.name : t.savePath + "/" + t.name
    }

    /// Makes a `LocalAccess` from a folder the user picked in an open panel.
    static func makeAccess(remotePath: String, folder: URL) throws -> LocalAccess {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let bookmark = try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        return LocalAccess(remotePath: remotePath, bookmark: bookmark, displayPath: folder.path(percentEncoded: false))
    }
}
