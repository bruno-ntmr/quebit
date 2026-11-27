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
    @State private var category = ""
    @State private var tags = ""
    @State private var startNow = true
    @State private var sequential = false
    @State private var firstLast = false
    @State private var skipChecking = false
    @State private var topOfQueue = false
    @State private var layout: ContentLayout = .original
    @State private var unwanted = Set<Int>()
    @State private var busy = false
    @State private var error: String?
    @State private var importing = false
    @State private var browsing = false

    struct LoadedTorrent: Identifiable {
        let id = UUID()
        let fileName: String
        let data: Data
        let meta: TorrentMetainfo?
    }

    private var single: TorrentMetainfo? { files.count == 1 && links.isEmpty ? files.first?.meta : nil }
    private var hasInput: Bool { !linkList.isEmpty || !files.isEmpty }
    private var linkList: [String] {
        links.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                optionsColumn
                    .frame(width: 320)
                    .padding(20)
                Divider()
                contentColumn
                    .frame(minWidth: 380, maxWidth: .infinity)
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
            .padding(16)
        }
        .frame(width: 820, height: 600)
        .onAppear(perform: load)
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
        Form {
            Section {
                LabeledContent("Server") { Text(verbatim: session.config.name) }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Save to")
                    HStack {
                        TextField("Save to", text: $savePath, prompt: Text("Default"))
                            .labelsHidden()
                            .font(.callout.monospaced())
                        Button("Browse…") { browsing = true }
                    }
                }
                if session.capabilities.contains(.categories) {
                Picker("Category", selection: $category) {
                    Text("None").tag("")
                    ForEach(session.store.categories.keys.sorted(), id: \.self) { Text(verbatim: $0).tag($0) }
                }
                .onChange(of: category) { _, new in
                    if let p = session.store.categories[new]?.savePath, !p.isEmpty { savePath = p }
                }
                }
                if session.capabilities.contains(.tags) {
                TextField("Tags", text: $tags, prompt: Text("Comma-separated"))
                }
                if session.capabilities.contains(.contentLayout) {
                Picker("Content layout", selection: $layout) {
                    Text("Original").tag(ContentLayout.original)
                    Text("Create subfolder").tag(ContentLayout.subfolder)
                    Text("Don't create subfolder").tag(ContentLayout.noSubfolder)
                }
                }
            }
            Section {
                Toggle("Start download", isOn: $startNow)
                // These add options exist only in qBittorrent's torrents/add.
                if session.kind == .qBittorrent {
                    Toggle("Sequential download", isOn: $sequential)
                    Toggle("First and last pieces first", isOn: $firstLast)
                    Toggle("Skip hash check", isOn: $skipChecking)
                    Toggle("Add to top of queue", isOn: $topOfQueue)
                }
            }
        }
        .formStyle(.columns)
    }

    @ViewBuilder private var contentColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Magnet links or URLs").font(.headline)
            TextEditor(text: $links)
                .font(.callout.monospaced())
                .frame(height: 70)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            HStack {
                Text("Torrent files").font(.headline)
                Spacer()
                Button("Choose Files…") { importing = true }
            }
            if let meta = single {
                FileChooser(meta: meta, unwanted: $unwanted)
            } else if files.isEmpty {
                Text("Drop .torrent files on the main window or choose them here.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            } else {
                List(files) { f in
                    Text(verbatim: f.meta?.name ?? f.fileName)
                }
                .listStyle(.bordered)
            }
        }
    }

    // MARK: Actions

    private func load() {
        links = pending.links.joined(separator: "\n")
        files = pending.files.compactMap(Self.read)
        if let clip = NSPasteboard.general.string(forType: .string), links.isEmpty, files.isEmpty,
           MagnetLink(clip) != nil,
           UserDefaults.standard.object(forKey: SettingsKey.suggestClipboardMagnets) as? Bool ?? true {
            links = clip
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
        request.savePath = savePath.isEmpty ? nil : savePath
        request.category = category.isEmpty ? nil : category
        request.tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        request.sequentialDownload = sequential
        request.firstLastPiecePriority = firstLast
        request.skipChecking = skipChecking
        request.addToTopOfQueue = topOfQueue
        request.contentLayout = layout
        // Deselecting files needs the torrent to exist first: add stopped, set priorities, then start.
        let needsFileSelection = single != nil && !unwanted.isEmpty
        request.startStopped = !startNow || needsFileSelection

        do {
            let req = request
            try await session.run { try await $0.add(req) }
            if needsFileSelection, let meta = single {
                try await applyFileSelection(hash: meta.infoHashV1, start: startNow)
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

/// Checkbox tree for a local .torrent before adding.
private struct FileChooser: View {
    let meta: TorrentMetainfo
    @Binding var unwanted: Set<Int>

    var body: some View {
        let nodes = FileNode.tree(meta.files.map {
            .init(index: $0.index, path: meta.isMultiFile ? "\(meta.name)/\($0.path)" : $0.path,
                  size: $0.size, progress: 0, priority: unwanted.contains($0.index) ? .doNotDownload : .normal)
        })
        let selected = meta.files.filter { !unwanted.contains($0.index) }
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
            Text("Will download \(Fmt.bytes(selected.reduce(0) { $0 + $1.size })) of \(Fmt.bytes(meta.totalSize)) · \(selected.count) of \(meta.files.count) files")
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
