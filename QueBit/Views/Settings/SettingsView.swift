import SwiftUI
import UniformTypeIdentifiers
import QueBitCore

struct SettingsView: View {
    private enum Pane: Hashable { case general, servers, notifications, about }
    @State private var tab: Pane = .servers
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("Servers", systemImage: "server.rack", value: .servers) { ServersSettings() }
            Tab("Notifications", systemImage: "bell", value: .notifications) { NotificationSettings() }
            Tab("About", systemImage: "info.circle", value: .about) { AboutPane() }
        }
        .frame(width: 720, height: 480)
        .onAppear { tab = model.servers.isEmpty ? .servers : tab }
    }
}

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.theme) private var theme: AppTheme = .system
    @AppStorage(SettingsKey.iconStyle) private var iconStyle: IconStyle = .outline
    @AppStorage(SettingsKey.accent) private var accent: AccentChoice = .amber
    @State private var accentChanged = false
    @AppStorage(SettingsKey.detailsPlacement) private var detailsPlacement: DetailsPlacement = .trailing
    @AppStorage(SettingsKey.menuBarMode) private var menuBarMode: MenuBarMode = .iconAndSpeed
    @AppStorage(SettingsKey.showAddOptions) private var showAddOptions = true
    @AppStorage(SettingsKey.suggestClipboardMagnets) private var clipboardMagnets = true
    @AppStorage(SettingsKey.isoDates) private var isoDates = false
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

                Picker("Dates in the list", selection: $isoDates) {
                    Text(verbatim: Date.now.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits)
                        .hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))).tag(false)
                    Text(verbatim: "2026-11-30 14:05").tag(true)
                }

                Picker("Torrent details", selection: $detailsPlacement) {
                    ForEach(DetailsPlacement.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                LabeledContent("Accent color") {
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 8) {
                            ForEach(AccentChoice.allCases) { choice in
                                AccentSwatch(choice: choice, selected: accent == choice) {
                                    accent = choice
                                    AccentChoice.applyAtLaunch()   // AppKit reads it on the next launch
                                    accentChanged = true
                                }
                            }
                        }
                        if accentChanged {
                            HStack(spacing: 8) {
                                Text("Applies after restart.").font(.caption).foregroundStyle(.secondary)
                                Button("Restart Now") { AppRelauncher.relaunch() }.controlSize(.small)
                            }
                        }
                    }
                }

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
                    HStack(spacing: 8) {
                        Text("The language changes after QueBit is restarted.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Restart Now") { AppRelauncher.relaunch() }.controlSize(.small)
                    }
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
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.3)),
                                                                      lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct NotificationSettings: View {
    @Environment(AppModel.self) private var model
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
                    .onChange(of: dock) { _, _ in DockProgress.update(Array(model.sessions.values)) }
            }
        }
        .formStyle(.grouped)
    }
}


/// A color dot like the accent picker in System Settings.
private struct AccentSwatch: View {
    let choice: AccentChoice
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if choice == .system {
                    // Like the "Multicolor" dot in System Settings, with the current system color in the middle.
                    Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red], center: .center))
                    Circle().fill(choice.swatch).padding(4)
                } else {
                    Circle().fill(choice.swatch)
                }
                Circle().strokeBorder(.black.opacity(0.15), lineWidth: 1)
                if selected {
                    Circle().fill(.white).frame(width: 6, height: 6)
                }
            }
            .frame(width: 18, height: 18)
            .padding(2)
            .overlay(Circle().strokeBorder(selected ? choice.swatch.opacity(0.5) : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(Text(choice.title))
        .accessibilityLabel(Text(choice.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum AppRelauncher {
    /// Starts a fresh copy once this one has quit, then quits.
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; /usr/bin/open "$2""#, "--", pid, path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

private struct AboutPane: View {
    @State private var copied = false
    @Environment(Updater.self) private var updater
    @State private var autoCheck = true
    @State private var autoDownload = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text(verbatim: "QueBit").font(.largeTitle.weight(.bold))
            Text("Version \(AppInfo.versionLabel)")
                .numeric(.title3)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("A native macOS remote for qBittorrent and Transmission.")
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Link(destination: AppInfo.repository) { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                Link(destination: AppInfo.releases) { Label("Releases", systemImage: "shippingbox") }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AppInfo.fullDescription, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Version Info", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
            .buttonStyle(.bordered)
            .padding(.top, 4)

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Toggle("Check for updates automatically", isOn: $autoCheck)
                            .onChange(of: autoCheck) { _, v in updater.automaticallyChecks = v }
                        Spacer()
                        Button("Check Now") { updater.checkForUpdates() }
                            .disabled(!updater.canCheck)
                    }
                    Toggle("Download and install updates in the background", isOn: $autoDownload)
                        .onChange(of: autoDownload) { _, v in updater.automaticallyDownloads = v }
                        .disabled(!autoCheck)
                    if let last = updater.lastCheck {
                        Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .padding(6)
            }
            .frame(maxWidth: 460)
            .padding(.top, 8)
            .onAppear {
                autoCheck = updater.automaticallyChecks
                autoDownload = updater.automaticallyDownloads
            }
            Spacer()
            Text(verbatim: "\(AppInfo.fullDescription) · © 2026 bruno-ntmr · MIT License")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
