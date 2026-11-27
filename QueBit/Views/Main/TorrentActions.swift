import SwiftUI
import QueBitCore

/// Torrent operations shared by the toolbar, the context menu and keyboard shortcuts.
struct TorrentActions {
    let session: ServerSession
    let hashes: Set<String>
    let present: (MainSheet) -> Void
    var quickLook: () -> Void = {}

    var isEmpty: Bool { hashes.isEmpty }
    private var list: [String] { Array(hashes) }
    var torrents: [Torrent] { session.torrents(for: hashes) }

    func start() { let h = list; session.perform { try await $0.start(h) } }
    func stop() { let h = list; session.perform { try await $0.stop(h) } }
    func forceStart(_ on: Bool) { let h = list; session.perform { try await $0.setForceStart(h, on) } }
    func recheck() { let h = list; session.perform { try await $0.recheck(h) } }
    func reannounce() { let h = list; session.perform { try await $0.reannounce(h) } }
    func move(_ m: QueueMove) { let h = list; session.perform { try await $0.moveInQueue(h, m) } }
    func setCategory(_ c: String) { let h = list; session.perform { try await $0.setCategory(h, c) } }
    func addTag(_ t: String) { let h = list; session.perform { try await $0.addTags(h, [t]) } }
    func removeTag(_ t: String) { let h = list; session.perform { try await $0.removeTags(h, [t]) } }
    func toggleSequential() { let h = list; session.perform { try await $0.toggleSequentialDownload(h) } }
    func toggleFirstLast() { let h = list; session.perform { try await $0.toggleFirstLastPiecePriority(h) } }

    func delete() { if !isEmpty { present(.delete(hashes)) } }
    func setLocation() { if !isEmpty { present(.location(hashes)) } }
    func rename() { if let h = hashes.first, hashes.count == 1 { present(.rename(h)) } }
    func limits() { if !isEmpty { present(.limits(hashes)) } }
    func newCategory() { present(.newCategory(hashes)) }
    func newTag() { present(.newTag(hashes)) }

    /// Opens the (single) torrent's file or folder on this Mac via the server's file-access mapping.
    func openContent() {
        guard let t = torrents.first else { return }
        let config = session.config
        Task {
            do { try await LocalFiles.open(t, config: config) }
            catch { session.commandError = error.localizedDescription }
        }
    }

    func revealInFinder() {
        let list = torrents
        let config = session.config
        Task {
            do { try await LocalFiles.revealInFinder(list, config: config) }
            catch { session.commandError = error.localizedDescription }
        }
    }

    func copy(_ values: [String]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(values.joined(separator: "\n"), forType: .string)
    }

    var canStart: Bool { torrents.contains { $0.state.isStopped || $0.state.isErrored } }
    var canStop: Bool { torrents.contains { !$0.state.isStopped } }
}

/// Context menu for the selected torrents.
struct TorrentContextMenu: View {
    let actions: TorrentActions

    var body: some View {
        let torrents = actions.torrents
        let session = actions.session
        let single = torrents.count == 1 ? torrents.first : nil
        let caps = session.capabilities

        if let single, single.progress >= 1 {
            Button { actions.openContent() } label: { SymbolLabel("Open", .open) }
            if session.config.localAccess != nil {
                OpenWithMenu(torrent: single, config: session.config)
            }
            Button { actions.quickLook() } label: { Label("Quick Look", systemImage: "eye") }
        }
        Button { actions.revealInFinder() } label: { SymbolLabel("Show in Finder", .reveal) }

        Divider()

        Button { actions.start() } label: { SymbolLabel("Start", .start) }
        Button { actions.stop() } label: { SymbolLabel("Stop", .stop) }
        if caps.contains(.forceStart) {
            Button {
                actions.forceStart(!torrents.allSatisfy(\.forceStart))
            } label: {
                SymbolLabel(torrents.allSatisfy(\.forceStart) ? "Disable Force Start" : "Force Start", .forceStart)
            }
        }

        Divider()

        Button { actions.setLocation() } label: { SymbolLabel("Set Location…", .location) }
        if single != nil, caps.contains(.rename) {
            Button { actions.rename() } label: { SymbolLabel("Rename…", .rename) }
        }

        if caps.contains(.categories) {
        Menu {
            Button("No Category") { actions.setCategory("") }
            Divider()
            ForEach(session.store.categories.keys.sorted(), id: \.self) { name in
                Toggle(isOn: Binding(get: { torrents.allSatisfy { $0.category == name } },
                                     set: { _ in actions.setCategory(name) })) { Text(verbatim: name) }
            }
            Divider()
            Button("New Category…") { actions.newCategory() }
        } label: { SymbolLabel("Category", .category) }
        }

        if caps.contains(.tags) {
        Menu {
            ForEach(session.store.tags.sorted(), id: \.self) { tag in
                let all = torrents.allSatisfy { $0.tags.contains(tag) }
                Toggle(isOn: Binding(get: { all }, set: { on in on ? actions.addTag(tag) : actions.removeTag(tag) })) {
                    Text(verbatim: tag)
                }
            }
            if !session.store.tags.isEmpty { Divider() }
            Button("New Tag…") { actions.newTag() }
        } label: { SymbolLabel("Tags", .tag) }
        }

        Menu {
            Button { actions.move(.top) } label: { SymbolLabel("Move to Top", .queueTop) }
            Button { actions.move(.up) } label: { SymbolLabel("Move Up", .queueUp) }
            Button { actions.move(.down) } label: { SymbolLabel("Move Down", .queueDown) }
            Button { actions.move(.bottom) } label: { SymbolLabel("Move to Bottom", .queueBottom) }
        } label: { SymbolLabel("Queue", .sequential) }
        .disabled(!session.store.serverState.queueing)

        Button { actions.limits() } label: { SymbolLabel("Speed Limits…", .limits) }

        if caps.contains(.sequentialDownload) {
            Toggle(isOn: Binding(get: { torrents.allSatisfy(\.sequentialDownload) }, set: { _ in actions.toggleSequential() })) {
                Text("Sequential Download")
            }
        }
        if caps.contains(.firstLastPiecePriority) {
            Toggle(isOn: Binding(get: { torrents.allSatisfy(\.firstLastPiecePriority) }, set: { _ in actions.toggleFirstLast() })) {
                Text("First and Last Pieces First")
            }
        }

        Divider()

        Button { actions.recheck() } label: { SymbolLabel("Force Recheck", .recheck) }
        Button { actions.reannounce() } label: { SymbolLabel("Force Reannounce", .reannounce) }

        Menu {
            Button("Name") { actions.copy(torrents.map(\.name)) }
            Button("Magnet Link") { actions.copy(torrents.map(\.magnetURI)) }
            Button("Info Hash") { actions.copy(torrents.map(\.hash)) }
            Button("Save Path") { actions.copy(torrents.map(\.savePath)) }
        } label: { SymbolLabel("Copy", .copy) }

        Divider()

        Button(role: .destructive) { actions.delete() } label: { SymbolLabel("Delete…", .delete) }
    }
}
