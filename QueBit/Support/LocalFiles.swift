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

    /// Resolved mapped folders, kept open (security scope started) for the whole session: Quick Look,
    /// drag & drop and "Open" hand the file to other apps, which read it after our call returns.
    private static var openRoots: [Data: URL] = [:]

    static func root(for access: LocalAccess) async throws -> URL {
        if let root = openRoots[access.bookmark],
           FileManager.default.fileExists(atPath: root.path(percentEncoded: false)) {
            return root
        }
        let root = try await resolveRoot(access)
        guard root.startAccessingSecurityScopedResource() else { throw Failure.unreachable }
        openRoots[access.bookmark] = root
        return root
    }

    /// Local URL of a server path (file or folder) under the mapped folder.
    static func localURL(for serverPath: String, config: ServerConfig) async throws -> URL {
        guard config.hasLocalFolders else { throw Failure.notConfigured }
        guard let access = config.localFolder(for: serverPath),
              let components = access.relativeComponents(of: serverPath) else {
            throw Failure.outsideMappedFolder(serverPath)
        }
        let root = try await root(for: access)
        let url = components.reduce(root) { $0.appending(path: $1) }
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw Failure.missing(url.path(percentEncoded: false))
        }
        return url
    }

    static func localURL(of torrent: Torrent, config: ServerConfig) async throws -> URL {
        try await localURL(for: contentPath(of: torrent), config: config)
    }

    /// Opens the torrent's content with the default app (a folder opens in Finder).
    static func open(_ torrent: Torrent, config: ServerConfig) async throws {
        NSWorkspace.shared.open(try await localURL(of: torrent, config: config))
    }

    static func revealInFinder(_ torrents: [Torrent], config: ServerConfig) async throws {
        var urls: [URL] = []
        for t in torrents { urls.append(try await localURL(of: t, config: config)) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// What Quick Look should show: the file itself, or for a folder torrent its largest file
    /// (the movie rather than the .nfo next to it).
    static func previewURL(of torrent: Torrent, config: ServerConfig) async throws -> URL {
        let url = try await localURL(of: torrent, config: config)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue else { return url }
        return await Task.detached(priority: .userInitiated) {
            var best: (URL, Int) = (url, -1)
            let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            var visited = 0
            while let item = walker?.nextObject() as? URL, visited < 2000 {
                visited += 1
                guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                if let size = values.fileSize, size > best.1 { best = (item, size) }
            }
            return best.0
        }.value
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
