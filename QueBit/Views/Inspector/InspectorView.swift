import SwiftUI
import QueBitCore

enum InspectorTab: String, CaseIterable, Identifiable {
    case general, files, trackers, peers
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .files: "Files"
        case .trackers: "Trackers"
        case .peers: "Peers"
        }
    }
}

/// Loads per-torrent details while the inspector shows them.
@Observable
final class TorrentDetails {
    let hash: String
    var properties: TorrentProperties?
    var pieces: [PieceState] = []
    var files: [TorrentFile] = []
    var trackers: [TorrentTracker] = []
    var peers = PeersStore(hash: "")
    var error: String?

    init(hash: String) {
        self.hash = hash
        peers = PeersStore(hash: hash)
    }

    func refresh(_ tab: InspectorTab, client: any TorrentBackend) async {
        do {
            switch tab {
            case .general:
                async let p = client.properties(hash: hash)
                async let s = client.pieceStates(hash: hash)
                (properties, pieces) = try await (p, s)
            case .files:
                files = try await client.files(hash: hash)
            case .trackers:
                trackers = try await client.trackers(hash: hash)
            case .peers:
                var next = peers
                next.apply(try await client.torrentPeers(hash: hash, rid: peers.rid))
                peers = next
            }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = userMessage(for: error)
        }
    }
}

/// `.narrow` — side inspector; `.wide` — panel under the list (details below).
enum InspectorLayout { case narrow, wide }

struct InspectorContainer: View {
    let session: ServerSession
    let selection: Set<String>
    var layout: InspectorLayout = .narrow
    @AppStorage(SettingsKey.inspectorTab) private var tab: InspectorTab = .general

    var body: some View {
        if selection.count == 1, let hash = selection.first, let torrent = session.store.torrents[hash] {
            InspectorView(session: session, torrent: torrent, tab: $tab, layout: layout)
                .id(hash)
        } else {
            ContentUnavailableView(selection.isEmpty ? "No Selection" : "\(selection.count) Torrents Selected",
                                   systemImage: "sidebar.right",
                                   description: Text("Select a torrent to see its details."))
        }
    }
}

struct InspectorView: View {
    let session: ServerSession
    let torrent: Torrent
    @Binding var tab: InspectorTab
    var layout: InspectorLayout = .narrow
    @State private var details: TorrentDetails

    init(session: ServerSession, torrent: Torrent, tab: Binding<InspectorTab>, layout: InspectorLayout = .narrow) {
        self.session = session
        self.torrent = torrent
        self.layout = layout
        _tab = tab
        _details = State(initialValue: TorrentDetails(hash: torrent.hash))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if layout == .wide {
                HStack(alignment: .center, spacing: 16) {
                    header
                    Spacer(minLength: 8)
                    tabPicker.fixedSize()
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
            } else {
                header
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                tabPicker
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                Divider()
            }

            Group {
                switch tab {
                case .general:
                    if layout == .wide {
                        WideGeneralTab(torrent: torrent, details: details, session: session)
                    } else {
                        GeneralTab(torrent: torrent, details: details, session: session)
                    }
                case .files: FilesTab(session: session, torrent: torrent, details: details)
                case .trackers: TrackersTab(details: details)
                case .peers: PeersTab(details: details)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task(id: tab) {
            // Poll the visible tab every 2 s while it is on screen.
            while !Task.isCancelled {
                await details.refresh(tab, client: session.client)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}


extension InspectorView {
    /// Progress ring, name, and chips for state, category and tags.
    var header: some View {
        HStack(alignment: .center, spacing: 12) {
            ProgressRing(fraction: torrent.progress, color: torrent.state.kind.color,
                         size: layout == .wide ? 44 : 54, lineWidth: layout == .wide ? 5 : 6)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: torrent.name)
                    .font(.headline)
                    .lineLimit(layout == .wide ? 1 : 2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 5) {
                    StatusChip(title: torrent.state.title, color: torrent.state.kind.color)
                    if !torrent.category.isEmpty {
                        StatusChip(title: LocalizedStringKey(torrent.category), color: Color("GlyphFolder"))
                    }
                    ForEach(torrent.tags.prefix(3), id: \.self) { tag in
                        StatusChip(title: LocalizedStringKey("#" + tag), color: Color("IconTag"))
                    }
                }
            }
        }
    }

    var tabPicker: some View {
        Picker("Section", selection: $tab) {
            ForEach(InspectorTab.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

/// Three-column "General" for the panel under the list.
private struct WideGeneralTab: View {
    let torrent: Torrent
    let details: TorrentDetails
    let session: ServerSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SummaryTiles(torrent: torrent, columns: 4)
                HStack(spacing: 10) {
                    Text("Pieces").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    PieceBar(pieces: details.pieces, progress: torrent.progress).frame(height: 12)
                    if let p = details.properties {
                        Text("\(p.piecesTotal) × \(Fmt.bytes(p.pieceSize)) (have \(p.piecesHave))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    }
                }
                HStack(alignment: .top, spacing: 24) {
                    column {
                        row("Size", Fmt.bytes(torrent.size))
                        row("Downloaded", Fmt.bytes(torrent.downloaded))
                        row("Uploaded", Fmt.bytes(torrent.uploaded))
                        row("Ratio", Fmt.ratio(torrent.ratio))
                        row("Remaining", torrent.state.isDownloading ? Fmt.eta(torrent.eta) : "—")
                    }
                    column {
                        row("Download speed", Fmt.speed(torrent.downloadSpeed, showZero: true))
                        row("Upload speed", Fmt.speed(torrent.uploadSpeed, showZero: true))
                        row("Download limit", Fmt.limit(torrent.downloadLimit))
                        row("Upload limit", Fmt.limit(torrent.uploadLimit))
                        row("Seeds", Fmt.peers(connected: torrent.connectedSeeds, total: torrent.totalSeeds))
                        row("Peers", Fmt.peers(connected: torrent.connectedLeechers, total: torrent.totalLeechers))
                    }
                    column {
                        GridRow {
                            Text("Save path").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                            SavePathText(session: session, torrent: torrent)
                        }
                        .font(.callout)
                        row("Added on", Fmt.date(torrent.addedOn))
                        if torrent.completedOn != nil { row("Completed on", Fmt.date(torrent.completedOn)) }
                        row("Time active", Fmt.duration(torrent.timeActive))
                        if let p = details.properties, !p.comment.isEmpty {
                            GridRow {
                                Text("Comment").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                                Text(Linkify.attributed(p.comment)).lineLimit(3).textSelection(.enabled)
                            }
                            .font(.callout)
                        }
                        row("Hash", torrent.hash, mono: true)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func column<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) { content() }
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ title: LocalizedStringKey, _ value: String, mono: Bool = false) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(verbatim: value)
                .font(mono ? .caption.monospaced() : .callout.monospacedDigit())
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
        }
        .font(.callout)
    }
}

// MARK: - Summary tiles

/// The four numbers people look for first.
struct SummaryTiles: View {
    let torrent: Torrent
    var columns = 2

    var body: some View {
        let downloading = torrent.progress < 1 && !torrent.state.isStopped
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            tile("Size", Fmt.bytes(torrent.size))
            if downloading {
                tile("Remaining", Fmt.eta(torrent.eta))
                tile("Download speed", Fmt.speed(torrent.downloadSpeed, showZero: true), Color.download)
            } else {
                tile("Uploaded", Fmt.bytes(torrent.uploaded))
                tile("Upload speed", Fmt.speed(torrent.uploadSpeed, showZero: true), Color("StatusSeeding"))
            }
            tile("Ratio", Fmt.ratio(torrent.ratio), torrent.ratio >= 1 ? Color("StatusSeeding") : nil)
        }
    }

    private func tile(_ title: LocalizedStringKey, _ value: String, _ color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(verbatim: value)
                .numeric(.title3, weight: .semibold)
                .foregroundStyle(color ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

// MARK: - General

private struct GeneralTab: View {
    let torrent: Torrent
    let details: TorrentDetails
    let session: ServerSession

    var body: some View {
        Form {
            Section {
                SummaryTiles(torrent: torrent)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            Section {
                PieceBar(pieces: details.pieces, progress: torrent.progress)
                    .frame(height: 14)
                if let p = details.properties {
                    Text("\(p.piecesTotal) × \(Fmt.bytes(p.pieceSize)) (have \(p.piecesHave))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: { Text("Pieces") }

            Section("Transfer") {
                LabeledContent("Size", value: Fmt.bytes(torrent.size))
                LabeledContent("Downloaded", value: Fmt.bytes(torrent.downloaded))
                LabeledContent("Uploaded", value: Fmt.bytes(torrent.uploaded))
                LabeledContent("Download speed", value: Fmt.speed(torrent.downloadSpeed))
                LabeledContent("Upload speed", value: Fmt.speed(torrent.uploadSpeed))
                LabeledContent("Remaining", value: torrent.state.isDownloading ? Fmt.eta(torrent.eta) : "—")
                LabeledContent("Seeds", value: Fmt.peers(connected: torrent.connectedSeeds, total: torrent.totalSeeds))
                LabeledContent("Peers", value: Fmt.peers(connected: torrent.connectedLeechers, total: torrent.totalLeechers))
                LabeledContent("Ratio", value: Fmt.ratio(torrent.ratio))
                LabeledContent("Download limit", value: Fmt.limit(torrent.downloadLimit))
                LabeledContent("Upload limit", value: Fmt.limit(torrent.uploadLimit))
                if let p = details.properties {
                    LabeledContent("Connections", value: "\(p.connections) (\(p.connectionsLimit))")
                    LabeledContent("Wasted", value: Fmt.bytes(p.totalWasted))
                }
                LabeledContent("Time active", value: Fmt.duration(torrent.timeActive))
            }

            Section("Information") {
                LabeledContent("Save path") { SavePathText(session: session, torrent: torrent) }
                LabeledContent("Category") { Text(verbatim: torrent.category.isEmpty ? "—" : torrent.category) }
                LabeledContent("Tags") { Text(verbatim: torrent.tags.isEmpty ? "—" : torrent.tagsText) }
                LabeledContent("Added on", value: Fmt.date(torrent.addedOn))
                if torrent.completedOn != nil { LabeledContent("Completed on", value: Fmt.date(torrent.completedOn)) }
                if let p = details.properties {
                    if let created = p.creationDate { LabeledContent("Created on", value: Fmt.date(created)) }
                    if !p.createdBy.isEmpty { LabeledContent("Created by") { Text(verbatim: p.createdBy) } }
                    if !p.comment.isEmpty { LabeledContent("Comment") { Text(Linkify.attributed(p.comment)).textSelection(.enabled) } }
                }
                LabeledContent("Hash") {
                    Text(verbatim: torrent.hash).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Map of downloaded pieces, downsampled to the available width.
struct PieceBar: View {
    let pieces: [PieceState]
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(.secondary.opacity(0.2)))
            guard !pieces.isEmpty else {
                let done = CGRect(x: 0, y: 0, width: size.width * progress, height: size.height)
                context.fill(Path(roundedRect: done, cornerRadius: 3), with: .color(Color.download))
                return
            }
            let columns = max(1, Int(size.width))
            let perColumn = Double(pieces.count) / Double(columns)
            for x in 0..<columns {
                let start = Int(Double(x) * perColumn)
                let end = max(start + 1, Int(Double(x + 1) * perColumn))
                let slice = pieces[start..<min(end, pieces.count)]
                let have = slice.filter { $0 == .downloaded }.count
                let partial = slice.contains(.downloading)
                guard have > 0 || partial else { continue }
                let color = have > 0 ? Color.download.opacity(0.35 + 0.65 * Double(have) / Double(slice.count))
                                     : Color.download.opacity(0.22)
                context.fill(Path(CGRect(x: CGFloat(x), y: 0, width: 1, height: size.height)), with: .color(color))
            }
        }
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityLabel(Text("Downloaded pieces"))
        .accessibilityValue(Text(Fmt.percent(progress)))
    }
}

// MARK: - Trackers & peers

private struct TrackersTab: View {
    let details: TorrentDetails

    var body: some View {
        Table(details.trackers) {
            TableColumn("URL") { t in Text(verbatim: t.displayURL).lineLimit(1).help(t.url) }
                .width(min: 120, ideal: 200)
            TableColumn("Status") { t in TrackerStatusText(status: t.status) }
                .width(min: 70, ideal: 90)
            TableColumn("Seeds") { t in Text(verbatim: t.isPseudo ? "" : "\(t.seeds)").monospacedDigit() }
                .width(min: 40, ideal: 50)
            TableColumn("Peers") { t in Text(verbatim: t.isPseudo ? "" : "\(t.peers)").monospacedDigit() }
                .width(min: 40, ideal: 50)
            TableColumn("Message") { t in Text(verbatim: t.message).lineLimit(1).help(t.message) }
                .width(min: 60, ideal: 120)
        }
        .alternatingRowBackgrounds(.disabled)
    }
}

private struct TrackerStatusText: View {
    let status: TorrentTracker.Status

    var body: some View {
        switch status {
        case .disabled: Text("Disabled").foregroundStyle(.secondary)
        case .notContacted: Text("Not contacted").foregroundStyle(.secondary)
        case .working: Text("Working").foregroundStyle(Color("StatusSeeding"))
        case .updating: Text("Updating")
        case .notWorking: Text("Not working").foregroundStyle(Color("StatusError"))
        case .unknown: Text("Unknown").foregroundStyle(.secondary)
        }
    }
}

private struct PeersTab: View {
    let details: TorrentDetails

    var body: some View {
        let peers = details.peers.peers.values.sorted { $0.downloadSpeed + $0.uploadSpeed > $1.downloadSpeed + $1.uploadSpeed }
        if peers.isEmpty {
            ContentUnavailableView("No Peers", systemImage: "person.2.slash")
        } else {
            Table(peers) {
                TableColumn("Address") { p in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: "\(flag(p.countryCode)) \(p.ip)").font(.callout.monospaced()).lineLimit(1)
                        Text(verbatim: p.client).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .width(min: 120, ideal: 180)
                TableColumn("Progress") { p in Text(Fmt.percent(p.progress)).monospacedDigit() }
                    .width(min: 50, ideal: 56)
                TableColumn("Down") { p in Text(Fmt.speed(p.downloadSpeed)).monospacedDigit() }
                    .width(min: 60, ideal: 70)
                TableColumn("Up") { p in Text(Fmt.speed(p.uploadSpeed)).monospacedDigit() }
                    .width(min: 60, ideal: 70)
                TableColumn("Flags") { p in Text(verbatim: p.flags).font(.caption.monospaced()) }
                    .width(min: 40, ideal: 50)
            }
            .alternatingRowBackgrounds(.disabled)
        }
    }

    private func flag(_ code: String) -> String {
        guard code.count == 2 else { return "" }
        return code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map { String($0) }.joined()
    }
}
