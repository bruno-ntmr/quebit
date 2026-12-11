import SwiftUI
import UniformTypeIdentifiers
import QueBitCore

// MARK: - Draft

/// Editable copy of a server's settings (+ password, which lives outside `ServerConfig`).
struct ServerDraft: Equatable {
    var id: UUID?
    var name = ""
    var url = ""
    var username = "admin"
    var password = ""
    var trustSelfSigned = false
    var connectOnLaunch = true
    var refresh: Double = 0   // 0 = server default
    /// File access: server folders and the same folders on this Mac.
    var folders: [FolderDraft] = []
    /// `nil` = detect automatically (only while adding a server).
    var kind: BackendKind?

    init() {}

    init(_ c: ServerConfig, password: String) {
        id = c.id; name = c.name; url = c.url.absoluteString; username = c.username
        self.password = password; trustSelfSigned = c.trustSelfSigned; connectOnLaunch = c.connectOnLaunch
        refresh = c.refreshInterval ?? 0
        folders = c.localFolders.map { FolderDraft(remoteFolder: $0.remotePath, access: $0) }
        kind = c.kind
    }

    var normalizedURL: URL? { ServerConfig.normalizedURL(from: url) }
    /// Transmission often runs without authentication; qBittorrent always has a login.
    var isValid: Bool { normalizedURL != nil && (kind == .transmission || kind == nil || !username.isEmpty) }

    var isPlainHTTPOutsideLAN: Bool {
        guard let url = normalizedURL, url.scheme == "http", let host = url.host() else { return false }
        let local = host == "localhost" || host.hasSuffix(".local") || host.hasPrefix("192.168.")
            || host.hasPrefix("10.") || host.hasPrefix("127.")
        return !local
    }

    func makeConfig(id: UUID) -> ServerConfig? {
        guard let url = normalizedURL else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var config = ServerConfig(id: id, name: trimmed.isEmpty ? (url.host() ?? "qBittorrent") : trimmed,
                                  url: url, username: username, trustSelfSigned: trustSelfSigned,
                                  connectOnLaunch: connectOnLaunch, refreshInterval: refresh > 0 ? refresh : nil)
        config.backendKind = kind ?? .qBittorrent
        config.localFolders = folders.compactMap { folder in
            guard var access = folder.access else { return nil }
            access.remotePath = folder.remoteFolder.isEmpty ? "/" : folder.remoteFolder
            return access
        }
        return config
    }
}

/// One "folder on the server ↔ the same folder on this Mac" pair.
struct FolderDraft: Equatable, Identifiable {
    var id = UUID()
    var remoteFolder = ""
    var access: LocalAccess?
}

// MARK: - Servers pane

struct ServersSettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    @State private var addingServer = false
    @State private var confirmRemoval = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.servers) { server in
                        ServerListRow(server: server, status: model.sessions[server.id]?.status)
                            .tag(server.id)
                    }
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds(.disabled)
                HStack(spacing: 0) {
                    Button { addingServer = true } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .help("Add server")
                    Divider().frame(height: 14)
                    Button { confirmRemoval = true } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .help("Remove server")
                        .disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 4)
            }
            .frame(width: 200)
            .padding([.leading, .top, .bottom], 20)

            Group {
                if let id = selection, model.servers.contains(where: { $0.id == id }) {
                    ServerEditor(serverID: id)
                        .id(id)
                } else {
                    ContentUnavailableView {
                        Label("No Server Selected", systemImage: "server.rack")
                    } actions: {
                        Button("Add Server…") { addingServer = true }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            selection = model.selectedServerID ?? model.servers.first?.id
            if model.servers.isEmpty { addingServer = true }
        }
        .sheet(isPresented: $addingServer) {
            NewServerSheet { id in selection = id }
        }
        .alert("Remove server “\(serverName)”?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) {
                guard let id = selection else { return }
                try? model.removeServer(id)
                selection = model.servers.first?.id
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Torrents on the server are not affected.")
        }
    }

    private var serverName: String {
        model.servers.first { $0.id == selection }?.name ?? ""
    }
}

private struct ServerListRow: View {
    let server: ServerConfig
    let status: ServerSession.Status?

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: server.name).lineLimit(1)
                Text(verbatim: "\(server.kind.displayName) · \(server.url.host() ?? "")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private var color: Color {
        switch status {
        case .connected: Color("StatusSeeding")
        case .failed: Color("StatusError")
        case .connecting: Color("StatusStalled")
        default: .secondary
        }
    }
}

// MARK: - Editor

private enum ServerTab: Hashable { case connection, files, advanced }

private struct ServerEditor: View {
    @Environment(AppModel.self) private var model
    let serverID: UUID

    @State private var draft = ServerDraft()
    @State private var initialPassword = ""
    @State private var loaded = false
    @State private var tab: ServerTab = .connection
    @State private var saveError: String?

    private var savedConfig: ServerConfig? {
        model.servers.first(where: { $0.id == serverID })
    }

    /// True when credentials/address/type differ from the saved server (saved explicitly to avoid
    /// reconnecting mid-typing and triggering qBittorrent's failed-login IP ban).
    private var hasConnectionChanges: Bool {
        guard loaded, let saved = savedConfig else { return false }
        let draftKind = draft.kind ?? .qBittorrent
        return draft.normalizedURL != saved.url
            || draft.username != saved.username
            || draft.password != initialPassword
            || draftKind != saved.kind
            || draft.name.trimmingCharacters(in: .whitespaces) != saved.name
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) {
                Text("Connection").tag(ServerTab.connection)
                Text("File Access").tag(ServerTab.files)
                Text("Advanced").tag(ServerTab.advanced)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 20)

            Form {
                switch tab {
                case .connection:
                    ConnectionSection(draft: $draft, session: model.sessions[serverID],
                                      canSave: hasConnectionChanges && draft.isValid, onSave: saveAll)
                case .files:
                    FileAccessSection(draft: $draft, session: model.sessions[serverID])
                case .advanced:
                    AdvancedSection(draft: $draft)
                }
                if let saveError {
                    Text(verbatim: saveError).foregroundStyle(Color("StatusError"))
                }
            }
            .formStyle(.grouped)
        }
        .onAppear(perform: load)
        .onChange(of: draft.folders) { _, _ in saveNonCredentialChanges() }
        .onChange(of: draft.refresh) { _, _ in saveNonCredentialChanges() }
        .onChange(of: draft.connectOnLaunch) { _, _ in saveNonCredentialChanges() }
        .onChange(of: draft.trustSelfSigned) { _, _ in saveNonCredentialChanges() }
    }

    private func load() {
        guard let config = savedConfig else { return }
        let password = model.password(for: serverID)
        initialPassword = password
        draft = ServerDraft(config, password: password)
        loaded = true
    }

    /// Applies toggles and folder mappings right away without touching unsaved URL/credential edits.
    private func saveNonCredentialChanges() {
        guard loaded, var config = savedConfig else { return }
        config.refreshInterval = draft.refresh > 0 ? draft.refresh : nil
        config.connectOnLaunch = draft.connectOnLaunch
        config.trustSelfSigned = draft.trustSelfSigned
        config.localFolders = draft.folders.compactMap { folder in
            guard var access = folder.access else { return nil }
            access.remotePath = folder.remoteFolder.isEmpty ? "/" : folder.remoteFolder
            return access
        }
        guard config != savedConfig else { return }
        do {
            try model.updateServer(config, password: initialPassword)
            saveError = nil
        } catch {
            saveError = String(localized: "Could not save the server: \(error.localizedDescription)")
        }
    }

    /// Saves connection details (name, type, address, username, password) and reconnects if needed.
    private func saveAll() {
        guard loaded, let config = draft.makeConfig(id: serverID) else { return }
        guard config != savedConfig || draft.password != initialPassword else { return }
        do {
            try model.updateServer(config, password: draft.password)
            initialPassword = draft.password
            draft.url = config.url.absoluteString
            draft.name = config.name
            saveError = nil
        } catch {
            saveError = String(localized: "Could not save the server: \(error.localizedDescription)")
        }
    }
}

private struct ConnectionSection: View {
    @Binding var draft: ServerDraft
    let session: ServerSession?
    let canSave: Bool
    let onSave: () -> Void
    @State private var testResult: Result<String, Error>?
    @State private var testing = false

    var body: some View {
        Section {
            LabeledContent("Name") {
                TextField("Name", text: $draft.name, prompt: Text("Home server"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .onSubmit(submitIfValid)
            }
            Picker("Server type", selection: Binding(get: { draft.kind ?? .qBittorrent }, set: { draft.kind = $0 })) {
                ForEach(BackendKind.allCases, id: \.self) { Text(verbatim: $0.displayName).tag($0) }
            }
            LabeledContent("Address") {
                TextField("Address", text: $draft.url, prompt: Text(verbatim: "http://nas.local:8080"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .onSubmit(submitIfValid)
            }
            LabeledContent("Username") {
                TextField("Username", text: $draft.username,
                          prompt: draft.kind == .transmission ? Text("Not required") : nil)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .onSubmit(submitIfValid)
            }
            LabeledContent("Password") {
                SecureField("Password", text: $draft.password)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .onSubmit(submitIfValid)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if draft.normalizedURL == nil {
                    Text("The server address is not valid.").foregroundStyle(Color("StatusError"))
                } else if draft.isPlainHTTPOutsideLAN {
                    Text("Connection without HTTPS: the password is sent in plain text.").foregroundStyle(Color("StatusStalled"))
                }
                #if DEBUG
                Text("Debug build: the password is stored in a file inside the app container.").foregroundStyle(.secondary)
                #else
                Text("The password is stored in the Keychain.").foregroundStyle(.secondary)
                #endif
            }
            .font(.caption)
        }
        Section {
            LabeledContent("Status") { statusView }
            HStack {
                switch testResult {
                case .success(let v): Label(v, systemImage: "checkmark.circle.fill").foregroundStyle(Color("StatusSeeding"))
                case .failure(let e): Label(userMessage(for: e), systemImage: "xmark.circle.fill").foregroundStyle(Color("StatusError"))
                case nil: EmptyView()
                }
                Spacer()
                if testing { ProgressView().controlSize(.small) }
                Button("Test Connection") { Task { await test() } }
                    .disabled(!draft.isValid || testing)
                Button("Save", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .font(.callout)
        }
    }

    private func submitIfValid() {
        if canSave { onSave() }
    }

    @ViewBuilder private var statusView: some View {
        switch session?.status {
        case .connected:
            if let v = session?.versionLabel { Text("Connected · \(v)") } else { Text("Connected") }
        case .connecting: Text("Connecting…")
        case .failed(let message): Text(verbatim: message).foregroundStyle(Color("StatusError")).lineLimit(2)
        default: Text("Disconnected").foregroundStyle(.secondary)
        }
    }

    private func test() async {
        guard let url = draft.normalizedURL else { return }
        testing = true
        defer { testing = false }
        do {
            testResult = .success(try await AppModel.testConnection(kind: draft.kind ?? .qBittorrent, url: url, username: draft.username,
                                                                    password: draft.password, trustSelfSigned: draft.trustSelfSigned))
        } catch {
            testResult = .failure(error)
        }
    }
}

private struct FileAccessSection: View {
    @Binding var draft: ServerDraft
    let session: ServerSession?

    var body: some View {
        ForEach($draft.folders) { $folder in
            FolderPairSection(folder: $folder, session: session) {
                draft.folders.removeAll { $0.id == folder.id }
            }
        }
        Section {
            Button("Add Folder") { addFolder() }
        } footer: {
            Text("Lets QueBit open downloaded files and show them in Finder. Add a pair for each place the server downloads to. A network disk is connected automatically when its password is saved in Finder.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The first pair defaults to the server's download folder.
    private func addFolder() {
        var folder = FolderDraft()
        if draft.folders.isEmpty, let session {
            let id = folder.id
            Task {
                guard let path = try? await session.client.defaultSavePath(), !path.isEmpty,
                      let i = draft.folders.firstIndex(where: { $0.id == id }), draft.folders[i].remoteFolder.isEmpty else { return }
                draft.folders[i].remoteFolder = path
            }
        }
        draft.folders.append(folder)
    }
}

private struct FolderPairSection: View {
    @Binding var folder: FolderDraft
    let session: ServerSession?
    let remove: () -> Void
    @State private var pickingLocalFolder = false
    @State private var browsingRemote = false
    @State private var check: String?
    @State private var checking = false

    var body: some View {
        Section {
            LabeledContent("Folder on server") {
                HStack {
                    Text(verbatim: folder.remoteFolder.isEmpty ? "—" : folder.remoteFolder)
                        .font(.callout.monospaced())
                        .lineLimit(1).truncationMode(.middle)
                    Button("Choose…") { browsingRemote = true }
                        .disabled(session == nil)
                }
            }
            .fileImporter(isPresented: $pickingLocalFolder, allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result else { return }
                do {
                    folder.access = try LocalFiles.makeAccess(remotePath: folder.remoteFolder, folder: url)
                    check = nil
                } catch {
                    check = error.localizedDescription
                }
            }
            .sheet(isPresented: $browsingRemote) {
                if let session { FolderPickerSheet(session: session, path: $folder.remoteFolder) }
            }
            LabeledContent("Folder on this Mac") {
                HStack {
                    Text(verbatim: folder.access?.displayPath ?? String(localized: "Not set"))
                        .font(.callout.monospaced())
                        .foregroundStyle(folder.access == nil ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                    Button("Choose…") { pickingLocalFolder = true }
                }
            }
            HStack {
                if checking { ProgressView().controlSize(.small) }
                if let check { Text(verbatim: check).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Check") { Task { await runCheck() } }.disabled(checking || folder.access == nil)
                Button("Remove", role: .destructive, action: remove)
            }
        }
    }

    private func runCheck() async {
        guard let access = folder.access else { return }
        checking = true
        defer { checking = false }
        do {
            let root = try await LocalFiles.resolveRoot(access)
            let ok = root.startAccessingSecurityScopedResource()
            defer { if ok { root.stopAccessingSecurityScopedResource() } }
            let count = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false)).count) ?? 0
            check = String(localized: "Available: \(root.path(percentEncoded: false)) · \(count) items")
        } catch {
            check = error.localizedDescription
        }
    }
}

private struct AdvancedSection: View {
    @Binding var draft: ServerDraft

    var body: some View {
        Section {
            Picker("Refresh", selection: $draft.refresh) {
                Text("Server default").tag(0.0)
                Text(verbatim: "1 s").tag(1.0)
                Text(verbatim: "3 s").tag(3.0)
                Text(verbatim: "5 s").tag(5.0)
            }
            Toggle("Connect on launch", isOn: $draft.connectOnLaunch)
            Toggle("Trust self-signed certificate", isOn: $draft.trustSelfSigned)
        }
    }
}

// MARK: - New server sheet

private struct NewServerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onAdded: (UUID) -> Void

    @State private var draft = ServerDraft()
    @State private var testing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Server").font(.title3.weight(.semibold))
            Form {
                TextField("Name", text: $draft.name, prompt: Text("Home server"))
                Picker("Server type", selection: $draft.kind) {
                    Text("Detect automatically").tag(BackendKind?.none)
                    ForEach(BackendKind.allCases, id: \.self) { Text(verbatim: $0.displayName).tag(Optional($0)) }
                }
                TextField("Address", text: $draft.url, prompt: Text(verbatim: "http://nas.local:8080"))
                TextField("Username", text: $draft.username, prompt: Text("Not required for Transmission"))
                SecureField("Password", text: $draft.password)
                Toggle("Trust self-signed certificate", isOn: $draft.trustSelfSigned)
            }
            .formStyle(.columns)
            .onAppear { draft.username = "" }
            if let error {
                Text(verbatim: error).font(.callout).foregroundStyle(Color("StatusError"))
            }
            HStack {
                if testing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { Task { await add() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.isValid || testing)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    /// Checks the connection first, so a typo does not end up as a broken saved server.
    private func add() async {
        guard let url = draft.normalizedURL else { return }
        testing = true
        error = nil
        defer { testing = false }
        do {
            if draft.kind == nil {
                guard let detected = await BackendFactory.detect(url: url, trustSelfSigned: draft.trustSelfSigned) else {
                    error = String(localized: "Could not recognise the server. Check the address or choose the server type.")
                    return
                }
                draft.kind = detected
            }
            let kind = draft.kind ?? .qBittorrent
            if kind == .qBittorrent, draft.username.isEmpty { draft.username = "admin" }
            _ = try await AppModel.testConnection(kind: kind, url: url, username: draft.username,
                                                  password: draft.password, trustSelfSigned: draft.trustSelfSigned)
            guard let config = draft.makeConfig(id: UUID()) else { return }
            try model.addServer(config, password: draft.password)
            model.select(config.id)
            onAdded(config.id)
            dismiss()
        } catch {
            self.error = userMessage(for: error)
        }
    }
}
