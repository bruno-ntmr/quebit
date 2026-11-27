import SwiftUI
import QueBitCore

struct MainToolbar: ToolbarContent {
    let session: ServerSession
    let actions: TorrentActions
    @Binding var showInspector: Bool
    let addFile: () -> Void
    let addLink: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: addFile) { SymbolLabel("Add Torrent File", .addFile) }
                .help("Add a .torrent file")
            Button(action: addLink) { SymbolLabel("Add Link", .addLink) }
                .help("Add a magnet link or URL")
        }

        ToolbarItemGroup(placement: .navigation) {
            Button(action: actions.start) { SymbolLabel("Start", .start) }
                .help("Start")
                .disabled(actions.isEmpty)
            Button(action: actions.stop) { SymbolLabel("Stop", .stop) }
                .help("Stop")
                .disabled(actions.isEmpty)
            Button(action: actions.delete) { SymbolLabel("Delete", .delete) }
                .help("Delete")
                .disabled(actions.isEmpty)
        }

        ToolbarItemGroup(placement: .navigation) {
            let queueDisabled = actions.isEmpty || !session.store.serverState.queueing
            Button { actions.move(.up) } label: { SymbolLabel("Move Up", .queueUp) }
                .help("Move up in queue")
                .disabled(queueDisabled)
            Button { actions.move(.down) } label: { SymbolLabel("Move Down", .queueDown) }
                .help("Move down in queue")
                .disabled(queueDisabled)
        }

        ToolbarItem(placement: .navigation) {
            ServerMenu(session: session, openServerSettings: { actions.present(.serverPreferences) })
        }

        ToolbarItemGroup(placement: .navigation) {
            if session.capabilities.contains(.serverPreferences) {
                Button { actions.present(.serverPreferences) } label: { SymbolLabel("Server Settings", .serverSettings) }
                    .help("Settings of the torrent server")
                    .disabled(!session.status.isConnected)
            }
            AltSpeedButton(session: session)
        }

        ToolbarItem(placement: .primaryAction) {
            DetailsToggle(isOn: $showInspector)
        }
    }
}

struct AltSpeedButton: View {
    let session: ServerSession

    var body: some View {
        let on = session.store.serverState.useAltSpeedLimits
        Toggle(isOn: Binding(get: { on }, set: { _ in session.perform { try await $0.toggleAltSpeedLimits() } })) {
            SymbolLabel("Alternative Speed Limits", .altSpeed)
        }
        .toggleStyle(.button)
        .help(on ? Text("Alternative speed limits are on") : Text("Alternative speed limits are off"))
    }
}

/// Server picker in the toolbar: name + connection status, like a popup button.
struct ServerMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let session: ServerSession
    let openServerSettings: () -> Void

    var body: some View {
        Menu {
            Section("Servers") {
                if model.canShowAllServers {
                    Button("All Servers") { model.showAllServers = true }
                }
                ForEach(model.servers) { server in
                    Toggle(isOn: Binding(get: { server.id == model.selectedServerID }, set: { _ in model.select(server.id) })) {
                        Text(verbatim: server.name)
                    }
                }
            }
            Divider()
            if session.capabilities.contains(.serverPreferences) {
                Button("Server Settings…", action: openServerSettings)
                    .disabled(!session.status.isConnected)
            }
            Button("Reconnect") {
                session.disconnect()
                session.connect()
            }
            Button("Manage Servers…") { openSettings() }
        } label: {
            HStack(spacing: 8) {
                SymbolIcon(.server)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: session.config.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Circle().fill(statusColor).frame(width: 6, height: 6)
                        statusText
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .menuIndicator(.visible)
        .fixedSize()
        .help(Text(verbatim: session.config.url.absoluteString))
    }

    private var statusColor: Color {
        switch session.status {
        case .connected: Color("StatusSeeding")
        case .connecting: Color("StatusStalled")
        case .failed: Color("StatusError")
        case .disconnected: .secondary
        }
    }

    @ViewBuilder private var statusText: some View {
        switch session.status {
        case .connected:
            if let v = session.versionLabel { Text("Connected · \(v)") } else { Text("Connected") }
        case .connecting: Text("Connecting…")
        case .failed: Text("No connection")
        case .disconnected: Text("Disconnected")
        }
    }
}

struct StatusBar: View {
    let session: ServerSession
    let shown: Int

    var body: some View {
        let s = session.store.serverState
        HStack(spacing: 16) {
            SpeedLimitMenu(direction: .download, speed: s.downloadSpeed, limit: s.downloadRateLimit) { value in
                session.perform { try await $0.setGlobalDownloadLimit(bytesPerSecond: value) }
            }
            SpeedLimitMenu(direction: .upload, speed: s.uploadSpeed, limit: s.uploadRateLimit) { value in
                session.perform { try await $0.setGlobalUploadLimit(bytesPerSecond: value) }
            }
            if s.useAltSpeedLimits {
                Label("Alternative limits", systemImage: "tortoise").foregroundStyle(Color("IconAltSpeed"))
            }
            Text("DHT: \(s.dhtNodes)")
            if session.isShowingCachedList {
                Label("Saved list — updating…", systemImage: "clock.arrow.circlepath")
                    .help(Text("Shown from the last session until the server responds."))
            }
            Spacer()
            Text("Downloaded: \(Fmt.bytes(s.allTimeDownloaded))")
            Text("Uploaded: \(Fmt.bytes(s.allTimeUploaded))")
            Text("Ratio: \(Fmt.ratio(s.globalRatio))")
            Text("Free: \(Fmt.bytes(s.freeSpaceOnDisk))")
        }
        .labelStyle(.titleAndIcon)
        .numeric(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Latching toolbar button for the details panel; the icon follows the "details on the side / below" setting.
struct DetailsToggle: View {
    @Binding var isOn: Bool
    @AppStorage(SettingsKey.detailsPlacement) private var placement: DetailsPlacement = .trailing

    var body: some View {
        Toggle(isOn: $isOn) {
            SymbolLabel("Details", placement == .bottom ? .detailsBottom : .inspector)
        }
        .toggleStyle(.button)
        .help(isOn ? Text("Hide torrent details") : Text("Show torrent details"))
    }
}
