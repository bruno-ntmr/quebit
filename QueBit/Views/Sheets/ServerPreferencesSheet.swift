import SwiftUI
import QueBitCore

/// Edits qBittorrent's own preferences (`app/preferences`). Only keys that changed are sent,
/// and only keys the server reports are shown — older/newer server versions simply show less/more.
@Observable
final class ServerPreferencesModel {
    private(set) var original: JSONObject = [:]
    var values: JSONObject = [:]
    var loading = true
    var error: String?

    var changes: JSONObject { values.filter { original[$0.key] != $0.value } }
    var hasChanges: Bool { !changes.isEmpty }

    func has(_ key: String) -> Bool { original[key] != nil }
    /// 5.x renamed "start_paused_enabled" to "add_stopped_enabled".
    var addStoppedKey: String { has("add_stopped_enabled") ? "add_stopped_enabled" : "start_paused_enabled" }

    func load(_ client: any TorrentBackend) async {
        loading = true
        defer { loading = false }
        do {
            original = try await client.preferences()
            values = original
            error = nil
        } catch {
            self.error = userMessage(for: error)
        }
    }

    func apply(_ client: any TorrentBackend) async throws {
        let diff = changes
        guard !diff.isEmpty else { return }
        try await client.setPreferences(diff)
        original.merge(diff) { _, new in new }
    }

    // MARK: Bindings

    func bool(_ key: String) -> Binding<Bool> {
        Binding(get: { self.values[key]?.bool ?? false }, set: { self.values[key] = .bool($0) })
    }

    func int(_ key: String) -> Binding<Int> {
        Binding(get: { self.values[key]?.int ?? 0 }, set: { self.values[key] = .number(Double($0)) })
    }

    func double(_ key: String) -> Binding<Double> {
        Binding(get: { self.values[key]?.double ?? 0 }, set: { self.values[key] = .number($0) })
    }

    func string(_ key: String) -> Binding<String> {
        Binding(get: { self.values[key]?.string ?? "" }, set: { self.values[key] = .string($0) })
    }

    /// Speed limit in bytes/s; negative ("not set") reads as 0 = unlimited.
    func bytes(_ key: String) -> Binding<Int64> {
        Binding(get: { max(0, self.values[key]?.int64 ?? 0) }, set: { self.values[key] = .number(Double(max(0, $0))) })
    }

    /// qBittorrent stores "not set" limits as -1. Shown as an empty field; clearing the field writes -1.
    func optionalDouble(_ key: String) -> Binding<Double?> {
        Binding(get: { (self.values[key]?.double).flatMap { $0 >= 0 ? $0 : nil } },
                set: { self.values[key] = .number($0.map { max(0, $0) } ?? -1) })
    }

    func optionalInt(_ key: String) -> Binding<Int?> {
        Binding(get: { (self.values[key]?.int).flatMap { $0 >= 0 ? $0 : nil } },
                set: { self.values[key] = .number(Double($0.map { max(0, $0) } ?? -1)) })
    }

    /// Switch for a limit: turning it on fills in `defaultValue` if the limit is still "not set" (-1),
    /// so an enabled limit never stays at -1.
    func limitToggle(_ enabledKey: String, value valueKey: String, defaultValue: Double) -> Binding<Bool> {
        Binding(get: { self.values[enabledKey]?.bool ?? false }, set: { on in
            self.values[enabledKey] = .bool(on)
            if on, (self.values[valueKey]?.double ?? -1) < 0 { self.values[valueKey] = .number(defaultValue) }
        })
    }

    /// Hour + minute keys as a `Date` for a time picker.
    func time(hour: String, minute: String) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(from: DateComponents(hour: self.values[hour]?.int ?? 0,
                                                       minute: self.values[minute]?.int ?? 0)) ?? .now
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            self.values[hour] = .number(Double(c.hour ?? 0))
            self.values[minute] = .number(Double(c.minute ?? 0))
        })
    }
}

private enum PrefsTab: Hashable { case downloads, speed, queue, connection, bittorrent }

struct ServerPreferencesSheet: View {
    let session: ServerSession
    @Environment(\.dismiss) private var dismiss
    @State private var model = ServerPreferencesModel()
    @State private var tab: PrefsTab = .downloads
    @State private var applying = false
    @State private var applyError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Server Settings").font(.title3.weight(.semibold))
                Text(verbatim: "· \(session.config.name)").foregroundStyle(.secondary)
                Spacer()
            }
            .padding([.horizontal, .top], 20)

            Picker("Section", selection: $tab) {
                Text("Downloads").tag(PrefsTab.downloads)
                Text("Speed").tag(PrefsTab.speed)
                Text("Queue").tag(PrefsTab.queue)
                Text("Connection").tag(PrefsTab.connection)
                Text(verbatim: "BitTorrent").tag(PrefsTab.bittorrent)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 14)

            Group {
                if model.loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = model.error {
                    ContentUnavailableView("Cannot load server settings", systemImage: "exclamationmark.triangle",
                                           description: Text(verbatim: error))
                } else {
                    Form {
                        switch tab {
                        case .downloads: DownloadsPrefs(model: model, session: session)
                        case .speed: SpeedPrefs(model: model)
                        case .queue: QueuePrefs(model: model)
                        case .connection: ConnectionPrefs(model: model, session: session)
                        case .bittorrent: BitTorrentPrefs(model: model)
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            .frame(maxHeight: .infinity)

            Divider()
            HStack {
                if let applyError { Text(verbatim: applyError).foregroundStyle(Color("StatusError")).lineLimit(2) }
                Spacer()
                if applying { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") { Task { await apply() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.hasChanges || applying)
            }
            .padding(16)
        }
        .frame(width: 640, height: 660)
        .task { await model.load(session.client) }
    }

    private func apply() async {
        applying = true
        defer { applying = false }
        do {
            try await model.apply(session.client)
            session.refreshNow()
            dismiss()
        } catch {
            applyError = userMessage(for: error)
        }
    }
}

// MARK: - Tabs

private struct DownloadsPrefs: View {
    let model: ServerPreferencesModel
    let session: ServerSession
    @State private var browsingSave = false
    @State private var browsingTemp = false

    var body: some View {
        Section("Saving") {
            LabeledContent("Default save path") {
                HStack {
                    TextField("Default save path", text: model.string("save_path")).labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                    Button("Browse…") { browsingSave = true }
                }
            }
            .sheet(isPresented: $browsingSave) { FolderPickerSheet(session: session, path: model.string("save_path")) }
            if model.has("temp_path_enabled") {
                Toggle("Keep incomplete torrents in", isOn: model.bool("temp_path_enabled"))
                if model.values["temp_path_enabled"]?.bool == true {
                    HStack {
                        TextField("Folder", text: model.string("temp_path")).labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
                        Button("Browse…") { browsingTemp = true }
                    }
                    .sheet(isPresented: $browsingTemp) { FolderPickerSheet(session: session, path: model.string("temp_path")) }
                }
            }
            if model.has("incomplete_files_ext") {
                Toggle(session.kind == .qBittorrent ? "Append .!qB extension to incomplete files" : "Append .part extension to incomplete files",
                       isOn: model.bool("incomplete_files_ext"))
            }
            if model.has("preallocate_all") {
                Toggle("Pre-allocate disk space for all files", isOn: model.bool("preallocate_all"))
            }
        }
        Section("Adding Torrents") {
            if model.has(model.addStoppedKey) {
                Toggle("Do not start the download automatically", isOn: model.bool(model.addStoppedKey))
            }
            if model.has("add_to_top_of_queue") {
                Toggle("Add to top of queue", isOn: model.bool("add_to_top_of_queue"))
            }
            if model.has("torrent_content_layout") {
                Picker("Content layout", selection: model.string("torrent_content_layout")) {
                    Text("Original").tag("Original")
                    Text("Create subfolder").tag("Subfolder")
                    Text("Don't create subfolder").tag("NoSubfolder")
                }
            }
            if model.has("torrent_stop_condition") {
                Picker("Stop condition", selection: model.string("torrent_stop_condition")) {
                    Text("None").tag("None")
                    Text("Metadata received").tag("MetadataReceived")
                    Text("Files checked").tag("FilesChecked")
                }
            }
        }
    }
}

private struct SpeedPrefs: View {
    let model: ServerPreferencesModel

    var body: some View {
        Section("Global Limits") {
            SpeedLimitPicker(title: "Download", bytesPerSecond: model.bytes("dl_limit"))
            SpeedLimitPicker(title: "Upload", bytesPerSecond: model.bytes("up_limit"))
        }
        Section {
            SpeedLimitPicker(title: "Download", bytesPerSecond: model.bytes("alt_dl_limit"))
            SpeedLimitPicker(title: "Upload", bytesPerSecond: model.bytes("alt_up_limit"))
            if model.has("scheduler_enabled") {
                Toggle("Use alternative limits on schedule", isOn: model.bool("scheduler_enabled"))
                if model.values["scheduler_enabled"]?.bool == true {
                    HStack {
                        DatePicker("From", selection: model.time(hour: "schedule_from_hour", minute: "schedule_from_min"),
                                   displayedComponents: .hourAndMinute)
                        DatePicker("To", selection: model.time(hour: "schedule_to_hour", minute: "schedule_to_min"),
                                   displayedComponents: .hourAndMinute)
                    }
                    Picker("Days", selection: model.int("scheduler_days")) {
                        Text("Every day").tag(0)
                        Text("Weekdays").tag(1)
                        Text("Weekends").tag(2)
                        ForEach(0..<7, id: \.self) { i in
                            Text(Calendar.current.standaloneWeekdaySymbols[(i + 1) % 7].capitalized).tag(3 + i)
                        }
                    }
                }
            }
        } header: {
            Text("Alternative Limits")
        } footer: {
            Text("Turned on with the turtle button in the toolbar or on schedule.").font(.caption).foregroundStyle(.secondary)
        }
        if model.has("limit_utp_rate") || model.has("limit_tcp_overhead") || model.has("limit_lan_peers") {
        Section("Rate Limit Settings") {
            if model.has("limit_utp_rate") { Toggle("Apply limits to µTP", isOn: model.bool("limit_utp_rate")) }
            if model.has("limit_tcp_overhead") { Toggle("Apply limits to transport overhead", isOn: model.bool("limit_tcp_overhead")) }
            if model.has("limit_lan_peers") { Toggle("Apply limits to peers on LAN", isOn: model.bool("limit_lan_peers")) }
        }
        }
    }
}

private struct QueuePrefs: View {
    let model: ServerPreferencesModel

    var body: some View {
        Section("Queue") {
            Toggle("Torrent queueing", isOn: model.bool("queueing_enabled"))
            if model.values["queueing_enabled"]?.bool == true {
                if model.has("max_active_downloads") {
                    IntField(title: "Maximum active downloads", value: model.int("max_active_downloads"))
                }
                if model.has("max_active_uploads") {
                    IntField(title: "Maximum active uploads", value: model.int("max_active_uploads"))
                }
                if model.has("max_active_torrents") {
                    IntField(title: "Maximum active torrents", value: model.int("max_active_torrents"))
                }
                if model.has("dont_count_slow_torrents") {
                    Toggle("Do not count slow torrents in these limits", isOn: model.bool("dont_count_slow_torrents"))
                }
            }
        }
        Section("Seeding Limits") {
            if model.has("max_ratio_enabled") {
            LimitRow(title: "When ratio reaches",
                     isOn: model.limitToggle("max_ratio_enabled", value: "max_ratio", defaultValue: 2)) {
                TextField("Ratio", value: model.optionalDouble("max_ratio"),
                          format: .number.precision(.fractionLength(0...2)), prompt: Text(verbatim: "2"))
            }
            }
            if model.has("max_seeding_time_enabled") {
            LimitRow(title: "When seeding time reaches, min",
                     isOn: model.limitToggle("max_seeding_time_enabled", value: "max_seeding_time", defaultValue: 1440)) {
                TextField("Minutes", value: model.optionalInt("max_seeding_time"), format: .number,
                          prompt: Text(verbatim: "1440"))
            }
            }
            if model.has("max_inactive_seeding_time_enabled") {
                LimitRow(title: "When inactive seeding time reaches, min",
                         isOn: model.limitToggle("max_inactive_seeding_time_enabled", value: "max_inactive_seeding_time",
                                                 defaultValue: 60)) {
                    TextField("Minutes", value: model.optionalInt("max_inactive_seeding_time"), format: .number,
                              prompt: Text(verbatim: "60"))
                }
            }
            if model.has("max_ratio_act") {
            Picker("Then", selection: model.int("max_ratio_act")) {
                Text("Stop torrent").tag(0)
                Text("Remove torrent").tag(1)
                Text("Remove torrent and its files").tag(3)
                Text("Enable super seeding").tag(2)
            }
            }
        }
    }
}

private struct ConnectionPrefs: View {
    let model: ServerPreferencesModel
    let session: ServerSession

    var body: some View {
        Section("Listening Port") {
            IntField(title: "Port for incoming connections", value: model.int("listen_port"), grouping: false)
            if model.has("random_port") { Toggle("Use a random port on each start", isOn: model.bool("random_port")) }
            if model.has("upnp") { Toggle("Use UPnP / NAT-PMP port forwarding", isOn: model.bool("upnp")) }
        }
        Section {
            if model.has("max_connec") { IntField(title: "Global maximum connections", value: model.int("max_connec")) }
            if model.has("max_connec_per_torrent") {
                IntField(title: "Maximum connections per torrent", value: model.int("max_connec_per_torrent"))
            }
            if model.has("max_uploads") { IntField(title: "Global maximum upload slots", value: model.int("max_uploads")) }
            if model.has("max_uploads_per_torrent") {
                IntField(title: "Maximum upload slots per torrent", value: model.int("max_uploads_per_torrent"))
            }
        } header: { Text("Connection Limits") } footer: {
            if session.kind == .qBittorrent {
                Text("−1 means no limit.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BitTorrentPrefs: View {
    let model: ServerPreferencesModel

    var body: some View {
        Section("Privacy") {
            if model.has("dht") { Toggle("DHT (decentralized network)", isOn: model.bool("dht")) }
            if model.has("pex") { Toggle("Peer Exchange (PeX)", isOn: model.bool("pex")) }
            if model.has("lsd") { Toggle("Local Peer Discovery", isOn: model.bool("lsd")) }
            if model.has("encryption") {
                Picker("Encryption", selection: model.int("encryption")) {
                    Text("Allow encryption").tag(0)
                    Text("Require encryption").tag(1)
                    Text("Disable encryption").tag(2)
                }
            }
            if model.has("anonymous_mode") { Toggle("Anonymous mode", isOn: model.bool("anonymous_mode")) }
        }
    }
}

// MARK: - Fields

/// Switch + value: the field is editable only while the limit is on.
private struct LimitRow<Field: View>: View {
    let title: LocalizedStringKey
    let isOn: Binding<Bool>
    @ViewBuilder let field: Field

    var body: some View {
        HStack {
            Toggle(title, isOn: isOn)
            field
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(width: 80)
                .multilineTextAlignment(.trailing)
                .disabled(!isOn.wrappedValue)
                .opacity(isOn.wrappedValue ? 1 : 0.4)
        }
    }
}

private struct IntField: View {
    let title: LocalizedStringKey
    let value: Binding<Int>
    var grouping = true

    var body: some View {
        LabeledContent(title) {
            TextField(title, value: value, format: grouping ? .number : .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .labelsHidden().frame(width: 90).multilineTextAlignment(.trailing)
        }
    }
}
