import AppKit
import UserNotifications
import QueBitCore

/// Posts "download finished" / "torrent failed" notifications and routes clicks on them back to the app.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Action: String { case show, open, reveal }

    /// Called on the main actor with the server, torrent hash and what the user clicked.
    var onAction: ((UUID, String, Action) -> Void)?

    private var authorized: Bool?
    private static let completedCategory = "quebit.completed"
    private static let errorCategory = "quebit.error"

    override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: Action.open.rawValue, title: String(localized: "Open"), options: [.foreground])
        let reveal = UNNotificationAction(identifier: Action.reveal.rawValue, title: String(localized: "Show in Finder"), options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.completedCategory, actions: [open, reveal], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.errorCategory, actions: [], intentIdentifiers: []),
        ])
    }

    func handle(_ change: MainDataStore.Change, server: ServerConfig) {
        guard !change.isFullUpdate else { return }
        let defaults = UserDefaults.standard
        // "Open" needs to know where the files are on this Mac.
        let completedCategory = !server.hasLocalFolders ? Self.errorCategory : Self.completedCategory
        if defaults.object(forKey: SettingsKey.notifyCompleted) as? Bool ?? true {
            for t in change.completed {
                post(title: String(localized: "Download complete"), body: "\(t.name) · \(Fmt.bytes(t.size))",
                     subtitle: server.name, id: "done-\(t.hash)", category: completedCategory,
                     server: server.id, hash: t.hash)
            }
        }
        if defaults.object(forKey: SettingsKey.notifyErrors) as? Bool ?? true {
            for t in change.failed {
                post(title: String(localized: "Torrent error"), body: t.name, subtitle: server.name,
                     id: "error-\(t.hash)", category: Self.errorCategory, server: server.id, hash: t.hash)
            }
        }
    }

    private func post(title: String, body: String, subtitle: String, id: String, category: String, server: UUID, hash: String) {
        let center = UNUserNotificationCenter.current()
        Task {
            if authorized == nil {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            }
            guard authorized == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = subtitle
            content.body = body
            content.sound = .default
            content.categoryIdentifier = category
            content.userInfo = ["server": server.uuidString, "hash": hash]
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let server = (info["server"] as? String).flatMap(UUID.init), let hash = info["hash"] as? String else { return }
        let action = Action(rawValue: response.actionIdentifier) ?? .show
        await MainActor.run {
            NSApp.activate()
            onAction?(server, hash, action)
        }
    }
}

/// Dock badge with the number of running downloads and a thin overall progress bar on the icon.
enum DockProgress {
    private static var view: DockProgressView?

    static func update(_ sessions: [ServerSession]) {
        let tile = NSApp.dockTile
        guard UserDefaults.standard.object(forKey: SettingsKey.dockProgress) as? Bool ?? true else {
            if view != nil || tile.badgeLabel != nil {
                view = nil
                tile.contentView = nil
                tile.badgeLabel = nil
                tile.display()
            }
            return
        }
        let downloading = sessions.flatMap { $0.torrents.filter { $0.state.isActivelyDownloading || $0.state == .metaDL } }
        tile.badgeLabel = downloading.isEmpty ? nil : "\(downloading.count)"
        let total = downloading.reduce(Int64(0)) { $0 + $1.size }
        let done = downloading.reduce(0.0) { $0 + Double($1.size) * $1.progress }
        // Rounded to 0.5 %: the bar is ~90 px wide, so finer steps only redraw the Dock tile for nothing.
        let fraction: Double? = downloading.isEmpty || total == 0 ? nil : (done / Double(total) * 200).rounded() / 200

        // Only replace `dockTile.contentView` while a progress bar is actually shown: when idle,
        // `contentView = nil` lets macOS render the native icon (full Liquid Glass framing & scale).
        guard let fraction else {
            if view != nil {
                view = nil
                tile.contentView = nil
                tile.display()
            }
            return
        }
        if view == nil {
            let v = DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            view = v
            tile.contentView = v
        }
        guard view?.fraction != fraction else { return }
        view?.fraction = fraction
        tile.display()
    }
}

private final class DockProgressView: NSView {
    var fraction: Double?

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        guard let fraction else { return }
        let bar = NSRect(x: bounds.width * 0.14, y: bounds.height * 0.1, width: bounds.width * 0.72, height: bounds.height * 0.085)
        let radius = bar.height / 2
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        let inner = bar.insetBy(dx: 2, dy: 2)
        var filled = inner
        filled.size.width = max(inner.height, inner.width * min(max(fraction, 0), 1))
        (AccentChoice.current == .amber ? (NSColor(named: "ProgressEnd") ?? .systemOrange) : .controlAccentColor).setFill()
        NSBezierPath(roundedRect: filled, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
    }
}
