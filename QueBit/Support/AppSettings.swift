import SwiftUI

enum SettingsKey {
    static let theme = "appearance.theme"
    /// Table dates as 2026-11-30 14:05 instead of the system format.
    static let isoDates = "appearance.isoDates"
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
    static let accent = "appearance.accent"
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

/// Color of buttons, checkboxes, selection and progress. Amber is QueBit's own; the others are the
/// macOS accent palette, applied through the system mechanism (a per-app `AppleAccentColor`), so table
/// selection, focus rings and every control follow it, not just SwiftUI views.
enum AccentChoice: String, CaseIterable, Identifiable {
    case system, amber, blue, purple, pink, red, orange, yellow, green, graphite
    var id: String { rawValue }

    /// Value of `AppleAccentColor`; nil = no per-app value.
    var systemValue: Int? {
        switch self {
        // macOS "Multicolor" means "the app decides", which would give our amber: use the system blue instead.
        case .system: Self.globalAccent == nil ? 4 : nil
        case .amber: nil
        case .red: 0
        case .orange: 1
        case .yellow: 2
        case .green: 3
        case .blue: 4
        case .purple: 5
        case .pink: 6
        case .graphite: -1
        }
    }

    /// Swatch color for the picker.
    var swatch: Color {
        switch self {
        case .system: Self.globalAccent.map(Self.color(for:)) ?? .blue
        case .amber: Color("AccentColor")
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .graphite: .gray
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .amber: "Amber"
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .graphite: "Graphite"
        }
    }

    /// The accent chosen in System Settings › Appearance (nil = Multicolor).
    static var globalAccent: Int? {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleAccentColor"] as? Int
    }

    private static func color(for value: Int) -> Color {
        switch value {
        case -1: .gray
        case 0: .red
        case 1: .orange
        case 2: .yellow
        case 3: .green
        case 5: .purple
        case 6: .pink
        default: .blue
        }
    }

    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: SettingsKey.accent) ?? "") ?? .amber
    }

    /// Writes the per-app accent. AppKit reads it when the app starts, so a change shows after a restart.
    static func applyAtLaunch() {
        if let value = current.systemValue {
            UserDefaults.standard.set(value, forKey: "AppleAccentColor")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleAccentColor")
        }
    }
}

extension Color {
    /// The accent AppKit actually uses (selection, focus, controls).
    static var systemAccent: Color { Color(nsColor: .controlAccentColor) }
}

extension Color {
    /// Downloading state, progress and download speeds: QueBit's amber, or the chosen accent.
    static var download: Color {
        AccentChoice.current == .amber ? Color("StatusDownloading") : .systemAccent
    }
}
