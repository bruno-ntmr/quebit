import SwiftUI
import QueBitCore

struct MenuBarLabel: View {
    let session: ServerSession?
    var showSpeed = true

    var body: some View {
        let s = session?.store.serverState
        if showSpeed, let s, s.downloadSpeed > 0 || s.uploadSpeed > 0 {
            Text("↓\(Fmt.speed(s.downloadSpeed, showZero: true)) ↑\(Fmt.speed(s.uploadSpeed, showZero: true))")
                .monospacedDigit()
        } else {
            Image("MenuBarIcon")
                .accessibilityLabel("QueBit")
        }
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let session = model.selectedSession {
                content(session)
            } else {
                Text("No servers").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("Open QueBit") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    @ViewBuilder
    private func content(_ session: ServerSession) -> some View {
        let s = session.store.serverState
        HStack {
            Circle().fill(session.status.isConnected ? Color("StatusSeeding") : Color("StatusError")).frame(width: 8, height: 8)
            Text(verbatim: session.config.name).font(.headline)
            Spacer()
        }
        HStack(spacing: 10) {
            speedCard(title: "Download", value: s.downloadSpeed, color: Color.download)
            speedCard(title: "Upload", value: s.uploadSpeed, color: Color("StatusSeeding"))
        }
        Toggle(isOn: Binding(get: { s.useAltSpeedLimits }, set: { _ in session.perform { try await $0.toggleAltSpeedLimits() } })) {
            Label("Alternative speed limits", systemImage: "tortoise")
        }
        .toggleStyle(.switch)

        let active = session.store.torrents.values
            .filter { $0.downloadSpeed > 0 || $0.uploadSpeed > 0 }
            .sorted { $0.downloadSpeed + $0.uploadSpeed > $1.downloadSpeed + $1.uploadSpeed }
            .prefix(5)
        if !active.isEmpty {
            Text("Active").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(active)) { t in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(verbatim: t.name).lineLimit(1)
                        Spacer()
                        Text(t.downloadSpeed > 0 ? Fmt.speed(t.downloadSpeed) : Fmt.speed(t.uploadSpeed))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    ProgressView(value: min(max(t.progress, 0), 1))
                        .tint(t.state.kind.color)
                        .controlSize(.mini)
                }
            }
        }
        if let clip = NSPasteboard.general.string(forType: .string), MagnetLink(clip) != nil {
            Button {
                model.pendingAdd = PendingAdd(links: [clip], files: [])
                openWindow(id: "main")
                NSApp.activate()
            } label: {
                Label("Add magnet from clipboard", systemImage: "plus")
            }
        }
    }

    private func speedCard(title: LocalizedStringKey, value: Int64, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value > 0 ? Fmt.speed(value) : "—").font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}
