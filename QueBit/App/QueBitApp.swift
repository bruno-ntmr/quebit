import SwiftUI
import QueBitCore

@main
struct QueBitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var updater = Updater()
    @AppStorage(SettingsKey.menuBarMode) private var menuBarMode: MenuBarMode = .iconAndSpeed

    var body: some Scene {
        Window("QueBit", id: "main") {
            MainWindow()
                .environment(model)
                .background(WindowFrameAutosave(name: "QueBit.MainWindow"))
                .onAppear { appDelegate.attach(model) }
                .frame(minWidth: 900, minHeight: 500)
        }
        .defaultSize(width: 1360, height: 820)
        .commands { AppCommands(model: model, updater: updater) }

        Settings {
            SettingsView()
                .environment(model)
                .environment(updater)
        }

        MenuBarExtra(isInserted: Binding(get: { menuBarMode != .hidden },
                                         set: { if !$0 { menuBarMode = .hidden } })) {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel(session: model.selectedSession, showSpeed: menuBarMode == .iconAndSpeed)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Receives magnet links and .torrent files from the system and applies the theme.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var pending: [URL] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        AccentChoice.applyAtLaunch()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.apply()
    }

    func attach(_ model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        if !pending.isEmpty {
            model.open(urls: pending)
            pending = []
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let model { model.open(urls: urls) } else { pending += urls }
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.saveCaches()
    }

    /// With the menu bar item hidden there is no other way back into the app, so quit with the last window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MenuBarMode(rawValue: UserDefaults.standard.string(forKey: SettingsKey.menuBarMode) ?? "") == .hidden
    }
}

enum Theme {
    /// `preferredColorScheme(nil)` does not revert a forced scheme on macOS, so the
    /// theme is applied app-wide through `NSApp.appearance` instead.
    static func apply(_ theme: AppTheme? = nil) {
        let theme = theme ?? AppTheme(rawValue: UserDefaults.standard.string(forKey: SettingsKey.theme) ?? "") ?? .system
        switch theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

struct AppCommands: Commands {
    let model: AppModel
    let updater: Updater
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKey.detailsPlacement) private var detailsPlacement: DetailsPlacement = .trailing

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About QueBit") {
                NSApp.orderFrontStandardAboutPanel(options: [
                    .applicationVersion: AppInfo.version,
                    .version: "\(AppInfo.build) · \(AppInfo.commit)",
                ])
            }
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!updater.canCheck)
        }
        CommandGroup(replacing: .newItem) {
            Button("Add Torrent File…") {
                openWindow(id: "main")
                NotificationCenter.default.post(name: .addTorrentFile, object: nil)
            }
            .keyboardShortcut("o")
            Button("Add Link…") {
                openWindow(id: "main")
                NotificationCenter.default.post(name: .addTorrentLink, object: nil)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Toggle("All Servers", isOn: Binding(get: { model.showAllServers }, set: { model.showAllServers = $0 }))
                .keyboardShortcut("0", modifiers: .command)
                .disabled(!model.canShowAllServers)
            Divider()
            Picker("Torrent details", selection: $detailsPlacement) {
                ForEach(DetailsPlacement.allCases) { Text($0.title).tag($0) }
            }
            Menu("Columns") {
                ForEach(TorrentColumns.all) { column in
                    Toggle(isOn: Binding(
                        get: { TorrentColumns.isVisible(column, in: model.columns) },
                        set: { model.columns[visibility: column.id] = $0 ? .visible : .hidden }
                    )) { Text(column.title) }
                }
                Divider()
                Button("Restore Default Columns") { model.columns = TableColumnCustomization<Torrent>() }
            }
        }
        TorrentCommands()
        CommandMenu("Transfers") {
            Button("Toggle Alternative Speed Limits") {
                model.selectedSession?.perform { try await $0.toggleAltSpeedLimits() }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Refresh") { model.selectedSession?.refreshNow() }
                .keyboardShortcut("r")
            Divider()
            Button("Server Settings…") {
                openWindow(id: "main")
                NotificationCenter.default.post(name: .serverPreferences, object: nil)
            }
            .keyboardShortcut(",", modifiers: [.command, .option])
        }
    }
}

/// What the Torrent menu acts on: the selection of the focused main window.
struct TorrentCommandTarget {
    let actions: TorrentActions
    let toggleDetails: () -> Void
}

extension FocusedValues {
    @Entry var torrentCommands: TorrentCommandTarget?
}

/// Torrent menu: keyboard shortcuts for the selected torrents.
struct TorrentCommands: Commands {
    @FocusedValue(\.torrentCommands) private var target
    @AppStorage(SettingsKey.inspectorTab) private var tab: InspectorTab = .general

    var body: some Commands {
        CommandMenu("Torrent") {
            let a = target?.actions
            let none = a?.isEmpty ?? true
            let single = a?.torrents.count == 1 ? a?.torrents.first : nil
            let finished = (single?.progress ?? 0) >= 1
            Button("Start") { a?.start() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!(a?.canStart ?? false))
            Button("Stop") { a?.stop() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!(a?.canStop ?? false))
            Button("Force Recheck") { a?.recheck() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(none)
            Button("Delete…") { a?.delete() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(none)
            Divider()
            Button("Open") { a?.openContent() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(!finished)
            if let single, finished, let session = a?.session, session.config.localAccess != nil {
                OpenWithMenu(torrent: single, config: session.config)
            }
            Button("Quick Look") { a?.quickLook() }
                .keyboardShortcut("y", modifiers: .command)
                .disabled(!finished)
            Button("Show in Finder") { a?.revealInFinder() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(none)
            Button("Set Location…") { a?.setLocation() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(none)
            Button("Rename…") { a?.rename() }
                .disabled(single == nil)
            Divider()
            Button("Show/Hide Details") { target?.toggleDetails() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(target == nil)
            ForEach(Array(InspectorTab.allCases.enumerated()), id: \.element) { i, t in
                Button(t.title) { tab = t }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    .disabled(target == nil)
            }
        }
    }
}

extension Notification.Name {
    static let addTorrentFile = Notification.Name("QueBit.addTorrentFile")
    static let addTorrentLink = Notification.Name("QueBit.addTorrentLink")
    static let serverPreferences = Notification.Name("QueBit.serverPreferences")
}

/// Lets AppKit remember the window's size and position (saved in user defaults, restored on launch).
struct WindowFrameAutosave: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView { Tracker(name: name) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Tracker: NSView {
        let name: String
        init(name: String) { self.name = name; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.frameAutosaveName != name else { return }
            window.setFrameAutosaveName(name)   // also restores the saved frame
        }
    }
}
