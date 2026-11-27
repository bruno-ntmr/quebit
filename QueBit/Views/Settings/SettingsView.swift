import SwiftUI
import UniformTypeIdentifiers
import QueBitCore

struct SettingsView: View {
    private enum Pane: Hashable { case general, servers, notifications }
    @State private var tab: Pane = .servers
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("Servers", systemImage: "server.rack", value: .servers) { ServersSettings() }
            Tab("Notifications", systemImage: "bell", value: .notifications) { NotificationSettings() }
        }
        .frame(width: 720, height: 480)
        .onAppear { tab = model.servers.isEmpty ? .servers : tab }
    }
}

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.theme) private var theme: AppTheme = .system
    @AppStorage(SettingsKey.iconStyle) private var iconStyle: IconStyle = .outline
    @AppStorage(SettingsKey.detailsPlacement) private var detailsPlacement: DetailsPlacement = .trailing
    @AppStorage(SettingsKey.menuBarMode) private var menuBarMode: MenuBarMode = .iconAndSpeed
    @AppStorage(SettingsKey.showAddOptions) private var showAddOptions = true
    @AppStorage(SettingsKey.suggestClipboardMagnets) private var clipboardMagnets = true
    @State private var language = AppLanguage.current
    @State private var languageChanged = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $theme) {
                    ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: theme) { _, new in Theme.apply(new) }

                Picker("Torrent details", selection: $detailsPlacement) {
                    ForEach(DetailsPlacement.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                LabeledContent("Icons") {
                    HStack(spacing: 12) {
                        ForEach(IconStyle.allCases) { style in
                            IconStyleCard(style: style, selected: iconStyle == style) { iconStyle = style }
                        }
                    }
                }

                Picker("Language", selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: language) { _, new in
                    new.apply()
                    languageChanged = true
                }
                if languageChanged {
                    Text("The language changes after QueBit is restarted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("Show in menu bar", selection: $menuBarMode) {
                    ForEach(MenuBarMode.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Menu Bar")
            } footer: {
                if menuBarMode == .hidden {
                    Text("Without the menu bar item QueBit quits when its window is closed, and there are no background notifications.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Adding Torrents") {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Show options when adding", isOn: $showAddOptions)
                    Text("When off, magnet links and .torrent files opened from Finder or a browser are added right away with the server's defaults.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Suggest magnet links from the clipboard", isOn: $clipboardMagnets)
            }
        }
        .formStyle(.grouped)
    }
}

private struct IconStyleCard: View {
    let style: IconStyle
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ForEach([AppSymbol.downloading, .seeding, .stalled, .errored], id: \.outline) { s in
                        Image(systemName: style == .color ? s.filled : s.outline)
                            .symbolRenderingMode(style == .color ? .hierarchical : .monochrome)
                            .foregroundStyle(style == .color ? s.tint : .primary)
                    }
                }
                .font(.title3)
                Text(style.title).font(.caption.weight(selected ? .semibold : .regular))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.background, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.3),
                                                                      lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct NotificationSettings: View {
    @AppStorage(SettingsKey.notifyCompleted) private var completed = true
    @AppStorage(SettingsKey.notifyErrors) private var errors = true
    @AppStorage(SettingsKey.dockProgress) private var dock = true

    var body: some View {
        Form {
            Section("Notifications") {
                Toggle("Download complete", isOn: $completed)
                Toggle("Torrent error", isOn: $errors)
            }
            Section {
                Toggle("Show download count and progress on the Dock icon", isOn: $dock)
                    .onChange(of: dock) { _, _ in DockProgress.update([]) }
            }
        }
        .formStyle(.grouped)
    }
}

