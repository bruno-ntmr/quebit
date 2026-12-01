import AppKit
import QueBitCore

/// Folder suggestions for a server path being typed: "/data/mo" → the folders in /data that start with "mo",
/// "/data/" → all of them. One request per folder, cached for the sheet's lifetime; recent paths that match come first.
@MainActor
final class PathSuggestions {
    private let client: any TorrentBackend
    private let canBrowse: Bool
    private var cache: [String: [String]] = [:]

    init(session: ServerSession) {
        client = session.client
        canBrowse = session.capabilities.contains(.remoteFolderBrowser)
    }

    func suggestions(for text: String, recent: [String]) async -> [String] {
        var items = recent.filter { $0.lowercased().hasPrefix(text.lowercased()) && $0 != text }
        guard canBrowse, let slash = text.lastIndex(of: "/") else { return items }
        let parent = slash == text.startIndex ? "/" : String(text[..<slash])
        let prefix = String(text[text.index(after: slash)...]).lowercased()
        let folders: [String]
        if let cached = cache[parent] {
            folders = cached
        } else {
            try? await Task.sleep(for: .milliseconds(150))   // typing fast: ask once, where the user stops
            guard !Task.isCancelled, let listed = try? await client.directoryContent(parent) else { return items }
            cache[parent] = listed
            folders = listed
        }
        for folder in folders.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let name = folder.split(separator: "/").last.map(String.init) ?? folder
            if name.lowercased().hasPrefix(prefix), !items.contains(folder) { items.append(folder) }
        }
        return Array(items.prefix(200))
    }
}

extension LocalFiles {
    /// Picks a folder in Finder inside one of the server's mapped folders (Settings › Servers › file access) and returns
    /// the matching server path. `nil` when cancelled; throws when the folder is outside all mapped ones.
    static func chooseServerFolder(config: ServerConfig, startingAt serverPath: String) async throws -> String? {
        guard config.hasLocalFolders else { throw Failure.notConfigured }
        // Mapped roots that are reachable now (a disconnected network disk is simply skipped).
        var roots: [(access: LocalAccess, url: URL)] = []
        for access in config.localFolders {
            if let url = try? await root(for: access) { roots.append((access, url)) }
        }
        guard let first = roots.first else { throw Failure.unreachable }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose a folder inside \(roots.map(\.url.lastPathComponent).joined(separator: ", "))")
        var start = first.url
        if let access = config.localFolder(for: serverPath), let root = roots.first(where: { $0.access == access }),
           let parts = access.relativeComponents(of: serverPath) {
            let url = parts.reduce(root.url) { $0.appending(path: $1) }
            start = FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : root.url
        }
        panel.directoryURL = start
        guard await panel.begin() == .OK, let picked = panel.url else { return nil }

        // The most specific root that contains the pick.
        let parts = picked.standardizedFileURL.pathComponents
        let match = roots.compactMap { root -> (LocalAccess, [String], Int)? in
            let rootParts = root.url.standardizedFileURL.pathComponents
            guard parts.count >= rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
            return (root.access, Array(parts.dropFirst(rootParts.count)), rootParts.count)
        }.max { $0.2 < $1.2 }
        guard let (access, rest, _) = match else { throw Failure.outsideMappedFolder(picked.path(percentEncoded: false)) }
        return access.serverPath(components: rest)
    }
}
