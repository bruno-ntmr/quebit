import SwiftUI
import UniformTypeIdentifiers
import QueBitCore

/// Add magnet links / URLs / .torrent files. For a single .torrent file the file list is
/// read locally, so files can be deselected before the download starts.
struct AddTorrentSheet: View {
    let session: ServerSession
    let pending: PendingAdd

    @Environment(\.dismiss) private var dismiss
    @State private var links = ""
    @State private var files: [LoadedTorrent] = []
    @State private var savePath = ""
    /// The server's own download folder, shown as the first suggestion.
    @State private var serverDefault: String?
    @State private var recentPaths: [String] = []
    @State private var category = ""
    @State private var tags = ""
    @State private var startNow = true
    @State private var sequential = false
    @State private var firstLast = false
    @State private var skipChecking = false
    @State private var topOfQueue = false
    @State private var layout: ContentLayout = .original
    @State private var seedingMode: SeedingLimitMode = .serverDefault
    @State private var limitRatio = true
    @State private var ratioValue: Double = 2
    @State private var limitSeedingTime = false
    @State private var seedingTimeMinutes: Int = 1440
    @State private var limitInactiveTime = false
    @State private var inactiveTimeMinutes: Int = 60
    @State private var unwanted = Set<Int>()
    @State private var busy = false
    @State private var error: String?
    @State private var importing = false
    @State private var browsing = false
    @State private var suggester: PathSuggestions?
    @State private var pathSuggestions: [String] = []
    @AppStorage(SettingsKey.magnetChooseFiles) private var magnetChooseFiles = true
    /// Magnet flow: added → waiting for metadata → choosing files.
    @State private var magnetStage: MagnetStage?
    @State private var finishingMagnet = false

    enum SeedingLimitMode: Hashable { case serverDefault, unlimited, custom }

    enum MagnetStage: Equatable {
        case waiting(hash: String)
        case choosing(hash: String, files: [FileNode.Entry])
        case failed(hash: String)
    }

    struct LoadedTorrent: Identifiable {
        let id = UUID()
        let fileName: String
        let data: Data
        let meta: TorrentMetainfo?
    }

    private var single: TorrentMetainfo? { files.count == 1 && links.isEmpty ? files.first?.meta : nil }
    private var hasInput: Bool { !linkList.isEmpty || !files.isEmpty }
    /// A single magnet link whose files can be picked once the server has fetched metadata.
    private var singleMagnet: MagnetLink? {
        guard files.isEmpty, linkList.count == 1, let m = MagnetLink(linkList[0]), m.infoHash?.count == 40 else { return nil }
        return m
    }
    private var linkList: [String] {
        links.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        Group {
            if let magnetStage { magnetView(magnetStage) } else { form }
        }
        .frame(width: 860, height: 560)
        .onAppear(perform: load)
    }

    private var form: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    optionsColumn
                        .padding(20)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: 356)
                Divider()
                contentColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(20)
            }
            Divider()
            HStack {
                if let error { Text(verbatim: error).foregroundStyle(Color("StatusError")).lineLimit(2) }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { Task { await add() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasInput || busy)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { files += urls.compactMap(Self.read) }
        }
        .sheet(isPresented: $browsing) {
            FolderPickerSheet(session: session, path: $savePath)
        }
    }

    // MARK: Columns

    private var optionsColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    label("Server")
                    Text(verbatim: session.config.name).fontWeight(.medium).lineLimit(1)
                }
                GridRow {
                    label("Save to")
                    HStack(spacing: 6) {
                        TextField("Save to", text: $savePath, prompt: Text(verbatim: serverDefault ?? ""))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .truncationMode(.head)
                            // Type a path: the server's folders under it and matching recent paths are offered.
                            .textInputSuggestions {
                                ForEach(pathSuggestions, id: \.self) { Text(verbatim: $0).textInputCompletion($0) }
                            }
                            .task(id: savePath) {
                                let suggester = suggester ?? PathSuggestions(session: session)
                                self.suggester = suggester
                                let found = await suggester.suggestions(for: savePath, recent: recentPaths)
                                if !Task.isCancelled { pathSuggestions = found }
                            }
                        Menu {
                            if let serverDefault {
                                Section("Server download folder") {
                                    Button { savePath = serverDefault } label: { Text(verbatim: serverDefault) }
                                }
                            }
                            let recent = recentPaths.filter { $0 != serverDefault }
                            if !recent.isEmpty {
                                Section("Recent") {
                                    ForEach(recent, id: \.self) { path in
                                        Button { savePath = path } label: { Text(verbatim: path) }
                                    }
                                }
                                Divider()
                                Button("Clear Recent") { recentPaths = []; RecentSavePaths.clear(session.id) }
                            }
                            Divider()
                            if session.config.hasLocalFolders {
                                Button("Choose in Finder…") { chooseInFinder() }
                            }
                            Button("Browse Server…") { browsing = true }
                        } label: {
                            Text("Browse…")
                        } primaryAction: {
                            // With the server's folder mapped to this Mac: the Finder panel; otherwise the server's list.
                            if session.config.hasLocalFolders { chooseInFinder() } else { browsing = true }
                        }
                        .fixedSize()
                    }
                }
                if session.capabilities.contains(.categories) {
                    GridRow {
                        label("Category")
                        Picker("Category", selection: $category) {
                            Text("Uncategorized").tag("")
                            ForEach(session.store.categories.keys.sorted(), id: \.self) { Text(verbatim: $0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: category) { _, new in
                            if let p = session.store.categories[new]?.savePath, !p.isEmpty { savePath = p }
                        }
                    }
                }
                if session.capabilities.contains(.tags) {
                    GridRow {
                        label("Tags")
                        TextField("Tags", text: $tags, prompt: Text("Comma-separated"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                    }
                }
                if session.capabilities.contains(.contentLayout) {
                    GridRow {
                        label("Layout")
                        Picker("Content layout", selection: $layout) {
                            Text("Original").tag(ContentLayout.original)
                            Text("Create subfolder").tag(ContentLayout.subfolder)
                            Text("Don't create subfolder").tag(ContentLayout.noSubfolder)
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Start download", isOn: $startNow)
                // These add options exist only in qBittorrent's torrents/add.
                if session.kind == .qBittorrent {
                    Toggle("Sequential download", isOn: $sequential)
                    Toggle("First and last pieces first", isOn: $firstLast)
                    Toggle("Skip hash check", isOn: $skipChecking)
                    Toggle("Add to top of queue", isOn: $topOfQueue)
                }
            }
            .toggleStyle(.checkbox)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            seedingLimitsSection
            Spacer(minLength: 0)
        }
    }

    private var seedingLimitsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Seeding limits").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Picker("Seeding limits", selection: $seedingMode) {
                    Text("Server default").tag(SeedingLimitMode.serverDefault)
                    Text("Unlimited").tag(SeedingLimitMode.unlimited)
                    Text("Custom").tag(SeedingLimitMode.custom)
                }
                .labelsHidden()
                .fixedSize()
            }
            if seedingMode == .custom {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Toggle("Ratio", isOn: $limitRatio)
                        Spacer(minLength: 4)
                        TextField("Ratio", value: $ratioValue, format: .number.precision(.fractionLength(0...2)))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .frame(width: 68)
                            .multilineTextAlignment(.trailing)
                            .disabled(!limitRatio)
                            .opacity(limitRatio ? 1 : 0.4)
                    }
                    if session.kind == .qBittorrent {
                        HStack(spacing: 6) {
                            Toggle("Seeding time", isOn: $limitSeedingTime)
                            Spacer(minLength: 4)
                            TextField("Minutes", value: $seedingTimeMinutes, format: .number.grouping(.never))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                                .frame(width: 68)
                                .multilineTextAlignment(.trailing)
                                .disabled(!limitSeedingTime)
                                .opacity(limitSeedingTime ? 1 : 0.4)
                            Text("min").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 6) {
                        Toggle("Inactive time", isOn: $limitInactiveTime)
                        Spacer(minLength: 4)
                        TextField("Minutes", value: $inactiveTimeMinutes, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .frame(width: 68)
                            .multilineTextAlignment(.trailing)
                            .disabled(!limitInactiveTime)
                            .opacity(limitInactiveTime ? 1 : 0.4)
                        Text("min").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    private func label(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    @ViewBuilder private var contentColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Magnet links or URLs").font(.headline)
            TextEditor(text: $links)
                .font(.callout.monospaced())
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 64)
                .background(.background.secondary, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            if singleMagnet != nil {
                Toggle("Choose files after metadata is received", isOn: $magnetChooseFiles)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Torrent files").font(.headline)
                Spacer()
                Button("Choose Files…") { importing = true }
            }
            .padding(.top, 10)
            if let meta = single {
                FileChooser(meta: meta, unwanted: $unwanted)
            } else if files.isEmpty {
                ContentUnavailableView {
                    Label("No Files", systemImage: "doc.badge.plus")
                } description: {
                    Text("Drop .torrent files on the main window or choose them here.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background.secondary, in: .rect(cornerRadius: 8))
            } else {
                List(files) { f in
                    Label { Text(verbatim: f.meta?.name ?? f.fileName).lineLimit(1).truncationMode(.middle) }
                        icon: { Image(systemName: "doc") }
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds(.disabled)
            }
        }
    }

    // MARK: Actions

    private func load() {
        recentPaths = RecentSavePaths.load(session.id)
        savePath = recentPaths.first ?? ""
        let client = session.client
        Task {
            guard let path = try? await client.defaultSavePath(), !path.isEmpty else { return }
            serverDefault = path
            if savePath.isEmpty { savePath = path }
        }
        links = pending.links.joined(separator: "\n")
        files = pending.files.compactMap(Self.read)
        if let clip = NSPasteboard.general.string(forType: .string), links.isEmpty, files.isEmpty,
           MagnetLink(clip) != nil,
           UserDefaults.standard.object(forKey: SettingsKey.suggestClipboardMagnets) as? Bool ?? true {
            links = clip
        }
    }

    private func chooseInFinder() {
        let start = savePath.trimmingCharacters(in: .whitespaces).isEmpty ? (serverDefault ?? "") : savePath
        Task {
            do {
                if let path = try await LocalFiles.chooseServerFolder(config: session.config, startingAt: start) { savePath = path }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private static func read(_ url: URL) -> LoadedTorrent? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return LoadedTorrent(fileName: url.lastPathComponent, data: data, meta: try? TorrentMetainfo(data: data))
    }

    private func add() async {
        busy = true
        error = nil
        defer { busy = false }

        var request = AddTorrentRequest(urls: linkList, files: files.map { .init(fileName: $0.fileName, data: $0.data) })
        let chosenPath = savePath.trimmingCharacters(in: .whitespaces)
        request.savePath = chosenPath.isEmpty ? nil : chosenPath
        request.category = category.isEmpty ? nil : category
        request.tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        request.sequentialDownload = sequential
        request.firstLastPiecePriority = firstLast
        request.skipChecking = skipChecking
        request.addToTopOfQueue = topOfQueue
        request.contentLayout = layout
        switch seedingMode {
        case .serverDefault:
            break
        case .unlimited:
            request.ratioLimit = .unlimited
            request.seedingTimeLimit = .unlimited
            request.inactiveSeedingTimeLimit = .unlimited
        case .custom:
            request.ratioLimit = limitRatio ? .custom(max(0, ratioValue)) : .unlimited
            request.seedingTimeLimit = limitSeedingTime ? .custom(max(0, seedingTimeMinutes)) : .unlimited
            request.inactiveSeedingTimeLimit = limitInactiveTime ? .custom(max(0, inactiveTimeMinutes)) : .unlimited
        }
        // Deselecting files needs the torrent to exist first: add stopped, set priorities, then start.
        let needsFileSelection = single != nil && !unwanted.isEmpty
        request.startStopped = !startNow || needsFileSelection
        let magnet = magnetChooseFiles ? singleMagnet : nil
        if magnet != nil {
            // qBittorrent stops by itself once metadata arrives; Transmission only fetches it while running.
            request.startStopped = false
            if session.kind == .qBittorrent { request.stopCondition = "MetadataReceived" }
        }

        do {
            let req = request
            try await session.run { try await $0.add(req) }
            if !chosenPath.isEmpty { RecentSavePaths.remember(chosenPath, for: session.id) }
            if needsFileSelection, let meta = single {
                try await applyFileSelection(hash: meta.infoHashV1, start: startNow)
            }
            if let hash = magnet?.infoHash {
                session.refreshNow()
                await waitForMetadata(hash: hash)
                return
            }
            dismiss()
        } catch {
            self.error = userMessage(for: error)
        }
    }

    private func applyFileSelection(hash: String, start: Bool) async throws {
        let client = session.client
        // Wait until the server knows the torrent (usually immediate).
        for _ in 0..<20 {
            if (try? await client.files(hash: hash))?.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let indexes = Array(unwanted)
        try await client.setFilePriority(hash: hash, fileIndexes: indexes, .doNotDownload)
        if start { try await client.start([hash]) }
        session.refreshNow()
    }
}

// MARK: - Magnet metadata

extension AddTorrentSheet {
    @ViewBuilder fileprivate func magnetView(_ stage: MagnetStage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch stage {
            case .waiting:
                Spacer()
                HStack { Spacer(); ProgressView().controlSize(.large); Spacer() }
                Text("Fetching metadata from peers…").font(.title3.weight(.semibold)).frame(maxWidth: .infinity)
                Text("The torrent has been added. Its file list appears as soon as the server receives it.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                Spacer()
            case .failed:
                Spacer()
                Text("Metadata hasn't arrived yet").font(.title3.weight(.semibold)).frame(maxWidth: .infinity)
                Text("The torrent stays on the server and will download all files once metadata arrives. You can deselect files later in the details.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                Spacer()
            case .choosing(_, let entries):
                Text("Choose files to download").font(.title3.weight(.semibold))
                FileChooser(entries: entries, unwanted: $unwanted)
            }
            Divider()
            HStack {
                if let error { Text(verbatim: error).foregroundStyle(Color("StatusError")).lineLimit(2) }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                switch stage {
                case .waiting(let hash):
                    Button("Remove Torrent", role: .destructive) { Task { await remove(hash) } }
                        .disabled(busy)
                    Button("Download All Files") { Task { await finishMagnet(hash: hash, unwanted: []) } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy)
                case .failed:
                    Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
                case .choosing(let hash, _):
                    Button("Remove Torrent", role: .destructive) { Task { await remove(hash) } }
                        .disabled(busy)
                    Button(startNow ? "Start Download" : "Done") { Task { await finishMagnet(hash: hash, unwanted: unwanted) } }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || unwantedAll)
                }
            }
        }
        .padding(20)
        .interactiveDismissDisabled()
    }

    private var unwantedAll: Bool {
        if case .choosing(_, let entries) = magnetStage { return !entries.isEmpty && entries.allSatisfy { unwanted.contains($0.index) } }
        return false
    }

    fileprivate func waitForMetadata(hash: String) async {
        magnetStage = .waiting(hash: hash)
        finishingMagnet = false
        unwanted = []
        let client = session.client
        let deadline = Date.now.addingTimeInterval(180)
        while Date.now < deadline {
            guard !finishingMagnet, case .waiting = magnetStage else { return }   // user chose "Download All"
            if let list = try? await client.files(hash: hash), !list.isEmpty {
                // Transmission starts downloading right away: hold it while the user decides.
                if session.kind != .qBittorrent { try? await client.stop([hash]) }
                guard !finishingMagnet, case .waiting = magnetStage else { return }
                magnetStage = .choosing(hash: hash, files: list.map {
                    .init(index: $0.index, path: $0.name, size: $0.size, progress: 0, priority: .normal)
                })
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
        if !finishingMagnet, case .waiting = magnetStage {
            if session.kind == .qBittorrent, startNow { try? await client.start([hash]) }
            magnetStage = .failed(hash: hash)
        }
    }

    fileprivate func finishMagnet(hash: String, unwanted: Set<Int>) async {
        busy = true
        finishingMagnet = true
        error = nil
        defer { busy = false }
        do {
            let client = session.client
            if !unwanted.isEmpty { try await client.setFilePriority(hash: hash, fileIndexes: Array(unwanted), .doNotDownload) }
            // qBittorrent: stopCondition may not have fired yet — start clears it. Transmission: was stopped above.
            if startNow { try await client.start([hash]) } else { try await client.stop([hash]) }
            session.refreshNow()
            dismiss()
        } catch {
            finishingMagnet = false
            self.error = userMessage(for: error)
        }
    }

    fileprivate func remove(_ hash: String) async {
        busy = true
        finishingMagnet = true
        defer { busy = false }
        try? await session.client.delete([hash], deleteFiles: true)
        session.refreshNow()
        dismiss()
    }
}

/// Checkbox tree of files before the download starts.
private struct FileChooser: View {
    let entries: [FileNode.Entry]
    @Binding var unwanted: Set<Int>

    init(entries: [FileNode.Entry], unwanted: Binding<Set<Int>>) {
        self.entries = entries
        _unwanted = unwanted
    }

    init(meta: TorrentMetainfo, unwanted: Binding<Set<Int>>) {
        self.init(entries: meta.files.map {
            .init(index: $0.index, path: meta.isMultiFile ? "\(meta.name)/\($0.path)" : $0.path,
                  size: $0.size, progress: 0, priority: .normal)
        }, unwanted: unwanted)
    }

    var body: some View {
        let nodes = FileNode.tree(entries.map {
            .init(index: $0.index, path: $0.path, size: $0.size, progress: 0,
                  priority: unwanted.contains($0.index) ? .doNotDownload : .normal)
        })
        let selected = entries.filter { !unwanted.contains($0.index) }
        let total = entries.reduce(Int64(0)) { $0 + $1.size }
        VStack(alignment: .leading, spacing: 6) {
            List {
                OutlineGroup(nodes, children: \.children) { node in
                    HStack {
                        Toggle(isOn: Binding(get: { node.isWanted }, set: { on in
                            if on { unwanted.subtract(node.fileIndexes) } else { unwanted.formUnion(node.fileIndexes) }
                        })) { EmptyView() }
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        Image(systemName: node.isFolder ? "folder" : "doc").foregroundStyle(.secondary)
                        Text(verbatim: node.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Fmt.bytes(node.size)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.bordered)
            .alternatingRowBackgrounds(.disabled)
            Text("Will download \(Fmt.bytes(selected.reduce(0) { $0 + $1.size })) of \(Fmt.bytes(total)) · \(selected.count) of \(entries.count) files")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct FolderPickerSheet: View {
    let session: ServerSession
    @Binding var path: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose Folder on Server").font(.title3.weight(.semibold))
            RemoteFolderBrowser(session: session, path: $draft)
                .frame(height: 300)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose") { path = draft; dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task {
            if path.isEmpty, let savePath = try? await session.client.defaultSavePath() {
                draft = savePath
            } else {
                draft = path.isEmpty ? "/" : path
            }
        }
    }
}

/// Last folders torrents were added to, per server (most recent first).
enum RecentSavePaths {
    private static func key(_ server: UUID) -> String { "add.recentPaths.\(server.uuidString)" }

    static func load(_ server: UUID) -> [String] {
        UserDefaults.standard.stringArray(forKey: key(server)) ?? []
    }

    static func remember(_ path: String, for server: UUID) {
        var list = load(server).filter { $0 != path }
        list.insert(path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(8)), forKey: key(server))
    }

    static func clear(_ server: UUID) { UserDefaults.standard.removeObject(forKey: key(server)) }
}
