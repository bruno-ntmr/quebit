import SwiftUI

enum SettingsKey {
    static let theme = "appearance.theme"
    static let iconStyle = "appearance.iconStyle"
    static let detailsPlacement = "appearance.detailsPlacement"
    static let menuBarMode = "menuBar.mode"
    static let language = "appearance.language"
    static let selectedServer = "servers.selected"
    static let notifyCompleted = "notifications.completed"
    static let notifyErrors = "notifications.errors"
    static let dockProgress = "dock.progress"
    static let inspectorTab = "inspector.tab"
    static let allServers = "window.allServers"
    static let showAddOptions = "add.showOptions"
    static let suggestClipboardMagnets = "add.clipboardMagnets"
    static let magnetChooseFiles = "add.magnetChooseFiles"
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// What QueBit shows in the menu bar.
enum MenuBarMode: String, CaseIterable, Identifiable {
    case iconAndSpeed, icon, hidden
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .iconAndSpeed: "Icon and speed"
        case .icon: "Icon only"
        case .hidden: "Don't show"
        }
    }
}

/// Where torrent details go, like Mail's "classic" vs. side-by-side layout.
enum DetailsPlacement: String, CaseIterable, Identifiable {
    case trailing, bottom
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .trailing: "On the Side"
        case .bottom: "Below the List"
        }
    }
}

enum IconStyle: String, CaseIterable, Identifiable {
    /// Monochrome outline symbols (default).
    case outline
    /// Filled symbols tinted by meaning.
    case color
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .outline: "Minimal"
        case .color: "Colorful"
        }
    }
}

/// UI language override. Applied through `AppleLanguages`, takes effect after relaunch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, ru
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Match System"
        case .en: "English"
        case .ru: "Русский"
        }
    }

    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: SettingsKey.language) ?? "") ?? .system
    }

    func apply() {
        let defaults = UserDefaults.standard
        defaults.set(rawValue, forKey: SettingsKey.language)
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
    }
}
