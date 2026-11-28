import SwiftUI
import Sparkle

/// Sparkle updates: daily background checks plus "Check for Updates…". The feed is the
/// appcast.xml attached to the latest GitHub release; every update is EdDSA-signed.
@Observable
final class Updater {
    @ObservationIgnored let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                                       userDriverDelegate: nil)
    private(set) var canCheck = false
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let value = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheck = value }
        }
    }

    var updater: SPUUpdater { controller.updater }

    func checkForUpdates() { controller.checkForUpdates(nil) }

    var automaticallyChecks: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloads: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { updater.automaticallyDownloadsUpdates = newValue }
    }

    var lastCheck: Date? { updater.lastUpdateCheckDate }
}
