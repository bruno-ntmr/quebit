import AppKit
import SwiftUI
import UniformTypeIdentifiers
import QueBitCore

/// "Open With" for finished torrents. A context menu is built synchronously, but finding the file on
/// this Mac may mount a network disk, so the target and its apps are resolved ahead of time
/// (when a torrent is selected) and kept here.
@Observable
final class OpenWithCache {
    static let shared = OpenWithCache()

    struct Target {
        /// The torrent's file, or its folder.
        let content: URL
        /// What decides the app list: the file itself, or the largest file of a folder (the movie, not the .nfo).
        let representative: URL
        let defaultApp: URL?
        /// Apps that can open the representative file, default first, then by name.
        let apps: [URL]
    }

    private var targets: [String: Target] = [:]
    @ObservationIgnored private var loading = Set<String>()

    private static func key(_ server: UUID, _ hash: String) -> String { "\(server.uuidString)/\(hash)" }

    func target(server: UUID, hash: String) -> Target? { targets[Self.key(server, hash)] }

    /// Resolves the target in the background; no-op when cached or not applicable.
    func prefetch(_ torrent: Torrent, config: ServerConfig) {
        guard torrent.progress >= 1, config.localAccess != nil else { return }
        let key = Self.key(config.id, torrent.hash)
        guard targets[key] == nil, !loading.contains(key) else { return }
        loading.insert(key)
        Task {
            defer { loading.remove(key) }
            guard let content = try? await LocalFiles.localURL(of: torrent, config: config),
                  let representative = try? await LocalFiles.previewURL(of: torrent, config: config) else { return }
            let ws = NSWorkspace.shared
            let defaultApp = ws.urlForApplication(toOpen: representative)
            var seen = Set<String>()
            let others = ws.urlsForApplications(toOpen: representative)
                .filter { $0 != defaultApp && seen.insert($0.lastPathComponent).inserted }
                .sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
            targets[key] = Target(content: content, representative: representative, defaultApp: defaultApp,
                                  apps: (defaultApp.map { [$0] } ?? []) + others)
        }
    }

    static func name(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path(percentEncoded: false))
            .replacingOccurrences(of: ".app", with: "")
    }

    static func icon(of app: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path(percentEncoded: false))
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    /// Opens with `app`. A folder goes to the app as a folder when the app takes folders (players
    /// build a playlist), otherwise its largest file does.
    static func open(_ target: Target, with app: URL) {
        let ws = NSWorkspace.shared
        let takesFolder = target.content != target.representative
            && ws.urlsForApplications(toOpen: target.content).contains(app)
        let url = target.content == target.representative || takesFolder ? target.content : target.representative
        ws.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// "Other…": pick any app from /Applications.
    static func chooseApp(for target: Target) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Open")
        panel.message = String(localized: "Choose an application to open “\(target.representative.lastPathComponent)”.")
        guard panel.runModal() == .OK, let app = panel.url else { return }
        open(target, with: app)
    }
}

/// The "Open With" submenu; disabled until the file has been found on this Mac.
struct OpenWithMenu: View {
    let torrent: Torrent
    let config: ServerConfig

    var body: some View {
        let cache = OpenWithCache.shared
        if let target = cache.target(server: config.id, hash: torrent.hash) {
            Menu {
                ForEach(Array(target.apps.enumerated()), id: \.element) { index, app in
                    Button {
                        OpenWithCache.open(target, with: app)
                    } label: {
                        Label {
                            if index == 0, app == target.defaultApp {
                                Text("\(OpenWithCache.name(of: app)) (default)")
                            } else {
                                Text(verbatim: OpenWithCache.name(of: app))
                            }
                        } icon: {
                            Image(nsImage: OpenWithCache.icon(of: app))
                        }
                    }
                    if index == 0, app == target.defaultApp, target.apps.count > 1 { Divider() }
                }
                Divider()
                Button("Other…") { OpenWithCache.chooseApp(for: target) }
            } label: {
                SymbolLabel("Open With", .open)
            }
        } else {
            Button {} label: { SymbolLabel("Open With", .open) }
                .disabled(true)
                .onAppear { cache.prefetch(torrent, config: config) }
        }
    }
}
