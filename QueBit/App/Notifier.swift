import Foundation
import UserNotifications
import QueBitCore

/// Posts "download finished" / "torrent failed" notifications.
final class Notifier {
    private var authorized: Bool?

    func handle(_ change: MainDataStore.Change, server: String) {
        guard !change.isFullUpdate else { return }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: SettingsKey.notifyCompleted) as? Bool ?? true {
            for t in change.completed {
                post(title: String(localized: "Download complete"),
                     body: "\(t.name) · \(Fmt.bytes(t.size))", subtitle: server, id: "done-\(t.hash)")
            }
        }
        if defaults.object(forKey: SettingsKey.notifyErrors) as? Bool ?? true {
            for t in change.failed {
                post(title: String(localized: "Torrent error"), body: t.name, subtitle: server, id: "error-\(t.hash)")
            }
        }
    }

    private func post(title: String, body: String, subtitle: String, id: String) {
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
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
