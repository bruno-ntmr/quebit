import SwiftUI
import UniformTypeIdentifiers
import QueBitCore

struct TorrentTableView: View {
    let session: ServerSession
    let torrents: [Torrent]
    let dataVersion: Int
    @Binding var selection: Set<String>
    let present: (MainSheet) -> Void
    let showInspector: () -> Void
    let quickLook: () -> Void
    /// A row to scroll to once (e.g. after a notification click); reset by the table.
    @Binding var scrollTarget: String?

    @State private var sortOrder: [KeyPathComparator<Torrent>]
    @State private var sortedTorrents: [Torrent]
    /// Read in the date columns so they redraw when the format changes in Settings.
    @AppStorage(SettingsKey.isoDates) private var isoDates = false
    @Environment(AppModel.self) private var model

    private struct SortKey: Equatable {
        let dataVersion: Int
        let sortOrder: [KeyPathComparator<Torrent>]
    }

    init(session: ServerSession, torrents: [Torrent], dataVersion: Int, selection: Binding<Set<String>>,
         present: @escaping (MainSheet) -> Void, showInspector: @escaping () -> Void,
         quickLook: @escaping () -> Void, scrollTarget: Binding<String?>) {
        self.session = session
        self.torrents = torrents
        self.dataVersion = dataVersion
        _selection = selection
        self.present = present
        self.showInspector = showInspector
        self.quickLook = quickLook
        _scrollTarget = scrollTarget
        let initialOrder = TorrentSort.load()
        _sortOrder = State(initialValue: initialOrder)
        _sortedTorrents = State(initialValue: Self.sort(torrents, by: initialOrder))
    }

    /// Sorted by the clicked column, ties broken by name and hash. Without the tie-breaker rows with
    /// equal values (100 %, "Queued") reshuffle on every refresh, because torrents come from a dictionary.
    private static func sort(_ torrents: [Torrent], by sortOrder: [KeyPathComparator<Torrent>]) -> [Torrent] {
        torrents.sorted { a, b in
            for comparator in sortOrder {
                switch comparator.compare(a, b) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: continue
                }
            }
            let byName = a.name.localizedStandardCompare(b.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return a.hash < b.hash
        }
    }

    var body: some View {
        @Bindable var model = model
        ScrollViewReader { proxy in
        Table(of: Torrent.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $model.columns) {
            primaryColumns
            secondaryColumns
        } rows: {
            ForEach(sortedTorrents) { torrent in
                TableRow(torrent)
                    .itemProvider { dragProvider(for: torrent) }
            }
        }
        .contextMenu(forSelectionType: String.self) { hashes in
            if !hashes.isEmpty {
                TorrentContextMenu(actions: TorrentActions(session: session, hashes: hashes, present: present,
                                                           quickLook: quickLook))
            }
        } primaryAction: { _ in
            showInspector()
        }
        // Alternating backgrounds also paint empty filler stripes below the last row.
        .alternatingRowBackgrounds(.disabled)
        .onChange(of: sortOrder) { _, new in TorrentSort.save(new) }
        .onChange(of: SortKey(dataVersion: dataVersion, sortOrder: sortOrder)) { _, key in
            sortedTorrents = Self.sort(torrents, by: key.sortOrder)
        }
        .onKeyPress(.space) {
            guard !selection.isEmpty else { return .ignored }
            quickLook()
            return .handled
        }
        .onDeleteCommand {
            if !selection.isEmpty { present(.delete(selection)) }
        }
        .overlay {
            if torrents.isEmpty { EmptyTableView(session: session) }
        }
        .onChange(of: scrollTarget, initial: true) { _, target in
            guard let target else { return }
            Task { @MainActor in
                proxy.scrollTo(target, anchor: .center)
                scrollTarget = nil
            }
        }
        }
    }

    /// Finished torrents drag out as their real files (into Finder, a player, Mail…), resolved through
    /// the server's file-access mapping only when the drop asks for the data.
    private func dragProvider(for torrent: Torrent) -> NSItemProvider? {
        let config = session.config
        guard torrent.progress >= 1, config.hasLocalFolders else { return nil }
        let provider = NSItemProvider()
        provider.suggestedName = torrent.name
        let type: UTType = FileKind.of(torrent) == .folder ? .folder : .data
        provider.registerFileRepresentation(for: type, visibility: .all, openInPlace: true) { completion in
            nonisolated(unsafe) let completion = completion
            Task { @MainActor in
                do { completion(try await LocalFiles.localURL(of: torrent, config: config), true, nil) }
                catch { completion(nil, false, error) }
            }
            return nil
        }
        return provider
    }

    @TableColumnBuilder<Torrent, KeyPathComparator<Torrent>>
    private var primaryColumns: some TableColumnContent<Torrent, KeyPathComparator<Torrent>> {
            TableColumn("Name", value: \.name) { (t: Torrent) in
                NameCell(torrent: t)
            }
            .width(min: 180, ideal: 250)
            .customizationID("name")
            .disabledCustomizationBehavior(.visibility)

            TableColumn("Size", value: \.size) { (t: Torrent) in
                Text(Fmt.bytes(t.size)).numeric()
            }
            .width(min: 56, ideal: 68)
            .alignment(.trailing)
            .customizationID("size")

            TableColumn("Progress", value: \.progress) { (t: Torrent) in
                ProgressCell(torrent: t)
            }
            .width(min: 90, ideal: 120)
            .customizationID("progress")

            TableColumn("Status", value: \.statusSortKey) { (t: Torrent) in
                StatusCell(torrent: t)
            }
            .width(min: 80, ideal: 110)
            .customizationID("status")

            TableColumn("Down Speed", value: \.downloadSpeed) { (t: Torrent) in
                Text(Fmt.speed(t.downloadSpeed)).numeric(weight: .semibold).tint(unlessSelected: Color.download)
            }
            .width(min: 56, ideal: 72)
            .alignment(.trailing)
            .customizationID("dlspeed")

            TableColumn("Up Speed", value: \.uploadSpeed) { (t: Torrent) in
                Text(Fmt.speed(t.uploadSpeed)).numeric().tint(unlessSelected: Color("StatusSeeding"))
            }
            .width(min: 56, ideal: 72)
            .alignment(.trailing)
            .customizationID("upspeed")

            TableColumn("ETA", value: \.etaSortKey) { (t: Torrent) in
                Text(t.state.isDownloading && !t.state.isStopped ? Fmt.eta(t.eta) : "").numeric()
            }
            .width(min: 44, ideal: 56)
            .alignment(.trailing)
            .customizationID("eta")

            TableColumn("Downloaded", value: \.downloaded) { (t: Torrent) in
                Text(Fmt.bytes(t.downloaded)).numeric().foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 76)
            .alignment(.trailing)
            .customizationID("downloaded")
            .defaultVisibility(.hidden)
    }

    @TableColumnBuilder<Torrent, KeyPathComparator<Torrent>>
    private var secondaryColumns: some TableColumnContent<Torrent, KeyPathComparator<Torrent>> {
            TableColumn("Seeds", value: \.seedsSortKey) { (t: Torrent) in
                PeerCountText(connected: t.connectedSeeds, total: t.totalSeeds)
            }
            .width(min: 44, ideal: 60)
            .alignment(.trailing)
            .customizationID("seeds")

            TableColumn("Peers", value: \.peersSortKey) { (t: Torrent) in
                PeerCountText(connected: t.connectedLeechers, total: t.totalLeechers)
            }
            .width(min: 44, ideal: 60)
            .alignment(.trailing)
            .customizationID("peers")

            TableColumn("Uploaded", value: \.uploaded) { (t: Torrent) in
                Text(Fmt.bytes(t.uploaded)).numeric().foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 76)
            .alignment(.trailing)
            .customizationID("uploaded")

            TableColumn("Ratio", value: \.ratio) { (t: Torrent) in
                Text(Fmt.ratio(t.ratio)).numeric(weight: t.ratio >= 1 ? .semibold : .regular)
                    .tint(unlessSelected: t.ratio >= 1 ? Color("StatusSeeding") : .primary)
            }
            .width(min: 40, ideal: 48)
            .alignment(.trailing)
            .customizationID("ratio")

            TableColumn("Category", value: \.category) { (t: Torrent) in
                Text(verbatim: t.category).lineLimit(1)
            }
            .width(min: 50, ideal: 72)
            .customizationID("category")

            TableColumn("Tags", value: \.tagsText) { (t: Torrent) in
                Text(verbatim: t.tagsText).lineLimit(1)
            }
            .width(min: 60, ideal: 90)
            .customizationID("tags")
            .defaultVisibility(.hidden)

            TableColumn("Added On", value: \.addedSortKey) { (t: Torrent) in
                Text(Fmt.shortDate(t.addedOn)).numeric().foregroundStyle(.secondary).id(isoDates)
            }
            .width(min: 106, ideal: 118)
            .customizationID("added")

            TableColumn("Completed On", value: \.completedSortKey) { (t: Torrent) in
                Text(Fmt.shortDate(t.completedOn)).numeric().foregroundStyle(.secondary).id(isoDates)
            }
            .width(min: 106, ideal: 118)
            .customizationID("completed")
            .defaultVisibility(.hidden)

            TableColumn("Save Path", value: \.savePath) { (t: Torrent) in
                Text(verbatim: t.savePath).lineLimit(1).truncationMode(.middle)
            }
            .width(min: 80, ideal: 160)
            .customizationID("savePath")
            .defaultVisibility(.hidden)

            TableColumn("Queue", value: \.queueSortKey) { (t: Torrent) in
                Text(t.queuePosition.map { "\($0)" } ?? "").numeric()
            }
            .width(min: 40, ideal: 50)
            .alignment(.trailing)
            .customizationID("queue")
            .defaultVisibility(.hidden)
    }
}

private struct EmptyTableView: View {
    let session: ServerSession

    var body: some View {
        switch session.status {
        case .connecting:
            ProgressView("Connecting…")
        case .failed(let message):
            ContentUnavailableView {
                Label("Cannot connect", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button("Retry") { session.refreshNow() }
            }
        default:
            ContentUnavailableView("No Torrents", systemImage: "tray", description: Text("Nothing matches this filter."))
        }
    }
}

/// Progress bar with the percentage drawn inside it. The label is drawn twice — in the regular
/// colour over the empty track and in white over the filled part — so it reads in both themes.
/// File-type glyph and name — nothing else, the other columns carry the details.
struct NameCell: View {
    let torrent: Torrent

    var body: some View {
        HStack(spacing: 8) {
            FileGlyph(kind: FileKind.of(torrent), size: 22)
            Text(verbatim: torrent.name)
                .fontWeight(.medium)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
        .help(torrent.name)
    }
}

/// Done torrents stay quiet (a check), active downloads get the animated bar, the rest a muted one.
struct ProgressCell: View {
    let torrent: Torrent

    var body: some View {
        Group {
            if torrent.progress >= 1 && !torrent.state.isChecking {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .tint(unlessSelected: Color("StatusSeeding"))
                    Text("Done")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            } else if torrent.state.isActivelyDownloading {
                ActiveProgressBar(fraction: torrent.progress)
            } else {
                QuietProgressBar(fraction: torrent.progress, tint: torrent.state.kind.color)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(Fmt.percent(torrent.progress)))
    }
}

/// Calm states as plain text; states that need a look as a colored chip.
struct StatusCell: View {
    let torrent: Torrent

    var body: some View {
        if torrent.state.needsAttention {
            StatusChip(title: torrent.state.title, color: torrent.state.kind.color)
        } else {
            Text(torrent.state.title)
                .tint(unlessSelected: torrent.state.kind == .downloading ? Color.download : .secondary)
                .lineLimit(1)
        }
    }
}

/// "3 (420)": connected count prominent, swarm size quiet.
struct PeerCountText: View {
    let connected: Int
    let total: Int

    var body: some View {
        (Text("\(connected)").foregroundStyle(connected > 0 ? .primary : .secondary)
         + Text(verbatim: " (\(total))").foregroundStyle(.tertiary))
            .numeric()
    }
}

/// Remembers the table's sort column and direction between launches.
enum TorrentSort {
    private static let columnKey = "torrents.sort.column"
    private static let ascendingKey = "torrents.sort.ascending"

    private static func comparator(_ id: String, _ order: SortOrder) -> KeyPathComparator<Torrent>? {
        switch id {
        case "name": KeyPathComparator(\Torrent.name, order: order)
        case "size": KeyPathComparator(\Torrent.size, order: order)
        case "progress": KeyPathComparator(\Torrent.progress, order: order)
        case "status": KeyPathComparator(\Torrent.statusSortKey, order: order)
        case "dlspeed": KeyPathComparator(\Torrent.downloadSpeed, order: order)
        case "upspeed": KeyPathComparator(\Torrent.uploadSpeed, order: order)
        case "eta": KeyPathComparator(\Torrent.etaSortKey, order: order)
        case "seeds": KeyPathComparator(\Torrent.seedsSortKey, order: order)
        case "peers": KeyPathComparator(\Torrent.peersSortKey, order: order)
        case "ratio": KeyPathComparator(\Torrent.ratio, order: order)
        case "downloaded": KeyPathComparator(\Torrent.downloaded, order: order)
        case "uploaded": KeyPathComparator(\Torrent.uploaded, order: order)
        case "category": KeyPathComparator(\Torrent.category, order: order)
        case "tags": KeyPathComparator(\Torrent.tagsText, order: order)
        case "added": KeyPathComparator(\Torrent.addedSortKey, order: order)
        case "completed": KeyPathComparator(\Torrent.completedSortKey, order: order)
        case "savePath": KeyPathComparator(\Torrent.savePath, order: order)
        case "queue": KeyPathComparator(\Torrent.queueSortKey, order: order)
        default: nil
        }
    }

    private static let ids = ["name", "size", "progress", "status", "dlspeed", "upspeed", "eta", "seeds", "peers",
                              "ratio", "downloaded", "uploaded", "category", "tags", "added", "completed", "savePath", "queue"]

    static func load() -> [KeyPathComparator<Torrent>] {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: columnKey) ?? "added"
        let ascending = defaults.object(forKey: ascendingKey) as? Bool ?? false
        let restored = comparator(id, ascending ? .forward : .reverse)
        return [restored ?? KeyPathComparator(\Torrent.addedSortKey, order: .reverse)]
    }

    static func save(_ order: [KeyPathComparator<Torrent>]) {
        guard let first = order.first,
              let id = ids.first(where: { comparator($0, .forward)?.keyPath == first.keyPath }) else { return }
        UserDefaults.standard.set(id, forKey: columnKey)
        UserDefaults.standard.set(first.order == .forward, forKey: ascendingKey)
    }
}
