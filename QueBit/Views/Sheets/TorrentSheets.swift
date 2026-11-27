import SwiftUI
import QueBitCore

/// Common sheet chrome: title, content, Cancel / primary button, error line, busy state.
struct SheetScaffold<Content: View>: View {
    let title: LocalizedStringKey
    let primaryTitle: LocalizedStringKey
    var primaryRole: ButtonRole? = nil
    var primaryDisabled = false
    let action: () async throws -> Void
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.weight(.semibold))
            content
            if let error {
                Text(verbatim: error).font(.callout).foregroundStyle(Color("StatusError"))
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(role: primaryRole) {
                    busy = true
                    error = nil
                    Task {
                        do {
                            try await action()
                            dismiss()
                        } catch {
                            self.error = userMessage(for: error)
                        }
                        busy = false
                    }
                } label: { Text(primaryTitle) }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(primaryRole == .destructive ? Color("StatusError") : nil)
                .disabled(primaryDisabled || busy)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
    }
}

struct DeleteSheet: View {
    let session: ServerSession
    let hashes: Set<String>
    @State private var deleteFiles = false

    var body: some View {
        let torrents = session.torrents(for: hashes)
        SheetScaffold(title: torrents.count == 1 ? "Delete Torrent?" : "Delete \(torrents.count) Torrents?",
                      primaryTitle: deleteFiles ? "Delete with Files" : "Delete",
                      primaryRole: deleteFiles ? .destructive : nil) {
            let h = Array(hashes)
            let files = deleteFiles
            try await session.run { try await $0.delete(h, deleteFiles: files) }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: torrents.prefix(5).map(\.name).joined(separator: "\n")
                     + (torrents.count > 5 ? "\n…" : ""))
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
                Toggle(isOn: $deleteFiles) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Also delete files from disk")
                        Text("\(Fmt.bytes(torrents.reduce(0) { $0 + $1.size })) on the server. This cannot be undone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
        .frame(width: 460)
    }
}

struct LocationSheet: View {
    let session: ServerSession
    let hashes: Set<String>
    @State private var path = ""

    var body: some View {
        SheetScaffold(title: "Set Location", primaryTitle: "Move", primaryDisabled: path.isEmpty) {
            let h = Array(hashes)
            let p = path
            try await session.run { try await $0.setLocation(h, to: p) }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Files are moved on the server.").font(.callout).foregroundStyle(.secondary)
                RemoteFolderBrowser(session: session, path: $path)
                    .frame(height: 280)
            }
        }
        .frame(width: 560)
        .onAppear { path = session.torrents(for: hashes).first?.savePath ?? "" }
    }
}

struct RenameSheet: View {
    let session: ServerSession
    let hash: String
    @State private var name = ""

    var body: some View {
        SheetScaffold(title: "Rename Torrent", primaryTitle: "Rename", primaryDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty) {
            let n = name.trimmingCharacters(in: .whitespaces)
            let h = hash
            try await session.run { try await $0.rename(h, to: n) }
        } content: {
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
        }
        .onAppear { name = session.store.torrents[hash]?.name ?? "" }
    }
}

struct LimitsSheet: View {
    let session: ServerSession
    let hashes: Set<String>
    @State private var download: Int64 = 0
    @State private var upload: Int64 = 0

    var body: some View {
        SheetScaffold(title: "Speed Limits", primaryTitle: "Apply") {
            let h = Array(hashes)
            let dl = download
            let ul = upload
            try await session.run { client in
                try await client.setDownloadLimit(h, bytesPerSecond: dl)
                try await client.setUploadLimit(h, bytesPerSecond: ul)
            }
        } content: {
            Form {
                SpeedLimitPicker(title: "Download", bytesPerSecond: $download)
                SpeedLimitPicker(title: "Upload", bytesPerSecond: $upload)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 120)
        }
        .onAppear {
            if let t = session.torrents(for: hashes).first {
                download = max(0, t.downloadLimit)
                upload = max(0, t.uploadLimit)
            }
        }
    }
}

struct NewCategorySheet: View {
    let session: ServerSession
    let hashes: Set<String>
    @State private var name = ""
    @State private var savePath = ""
    @State private var browsing = false

    var body: some View {
        SheetScaffold(title: "New Category", primaryTitle: "Create", primaryDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty) {
            let n = name.trimmingCharacters(in: .whitespaces)
            let p = savePath
            let h = Array(hashes)
            try await session.run { client in
                try await client.createCategory(n, savePath: p)
                if !h.isEmpty { try await client.setCategory(h, n) }
            }
        } content: {
            Form {
                TextField("Name", text: $name)
                HStack {
                    TextField("Save path", text: $savePath, prompt: Text("Default"))
                    Button("Browse…") { browsing = true }
                }
            }
            .formStyle(.columns)
        }
        .sheet(isPresented: $browsing) { FolderPickerSheet(session: session, path: $savePath) }
    }
}

struct NewTagSheet: View {
    let session: ServerSession
    let hashes: Set<String>
    @State private var name = ""

    var body: some View {
        SheetScaffold(title: "New Tag", primaryTitle: "Create", primaryDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty) {
            let tags = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let h = Array(hashes)
            try await session.run { client in
                try await client.createTags(tags)
                if !h.isEmpty { try await client.addTags(h, tags) }
            }
        } content: {
            TextField("Tag", text: $name, prompt: Text("Comma-separated"))
                .textFieldStyle(.roundedBorder)
        }
    }
}

/// Column-less folder browser for paths on the *server* (`app/getDirectoryContent`).
struct RemoteFolderBrowser: View {
    let session: ServerSession
    @Binding var path: String
    @State private var folders: [String] = []
    @State private var error: String?
    @State private var listed = ""
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button { go(parent(of: path)) } label: { Image(systemName: "chevron.up") }
                    .help("Parent folder")
                    .disabled(path == "/" || path.isEmpty)
                TextField("Path", text: $path)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .onSubmit { go(path) }
            }
            if session.capabilities.contains(.remoteFolderBrowser) {
                List(folders, id: \.self) { folder in
                    Button { go(folder) } label: {
                        Label { Text(verbatim: name(of: folder)) } icon: { SymbolIcon(.category) }
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.bordered)
                .overlay {
                    if loading && folders.isEmpty {
                        ProgressView().controlSize(.small)
                    } else if let error {
                        Text(verbatim: error).font(.callout).foregroundStyle(.secondary).padding()
                    } else if folders.isEmpty {
                        Text("No subfolders").font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("This server cannot list its folders. Enter the path on the server.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if let free = Optional(session.store.serverState.freeSpaceOnDisk), free > 0 {
                Text("Free space: \(Fmt.bytes(free))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: path) {
            guard session.capabilities.contains(.remoteFolderBrowser) else { return }
            // Debounce typing; show a spinner instead of a premature "No subfolders".
            if path != listed { loading = true; folders = [] }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await load(path)
            loading = false
        }
    }

    private func go(_ p: String) { path = p }

    private func load(_ p: String) async {
        guard !p.isEmpty, p != listed else { return }
        do {
            folders = try await session.client.directoryContent(p)
                .filter { !name(of: $0).hasPrefix("#") && !name(of: $0).hasPrefix(".") }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            error = nil
            listed = p
        } catch {
            folders = []
            self.error = String(localized: "Cannot open this folder on the server.")
        }
    }

    private func name(of p: String) -> String {
        p.split(separator: "/").last.map(String.init) ?? p
    }

    private func parent(of p: String) -> String {
        var parts = p.split(separator: "/")
        guard !parts.isEmpty else { return "/" }
        parts.removeLast()
        return "/" + parts.joined(separator: "/")
    }
}
