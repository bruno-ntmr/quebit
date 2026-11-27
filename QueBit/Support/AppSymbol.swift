import SwiftUI
import QueBitCore

/// Every icon in the app goes through here, so the "Minimal / Colorful" setting
/// switches all of them at once. Views never pick symbol names or tints themselves.
enum AppSymbol {
    case all, downloading, seeding, completed, stopped, active, inactive, stalled, checking, moving, errored
    case category, uncategorized, tag, untagged, tracker, server
    case open, reveal, addFile, addLink, start, stop, forceStart, delete
    case queueTop, queueUp, queueDown, queueBottom
    case altSpeed, serverSettings, inspector, detailsBottom, recheck, reannounce, location, rename, copy, limits, sequential, settings

    /// Outline symbol used by the minimal set.
    var outline: String {
        switch self {
        case .all: "square.grid.2x2"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .completed: "checkmark.circle"
        case .stopped: "stop.circle"
        case .active: "bolt.circle"
        case .inactive: "moon.zzz"
        case .stalled: "hourglass.circle"
        case .checking: "arrow.triangle.2.circlepath.circle"
        case .moving: "arrow.forward.circle"
        case .errored: "exclamationmark.triangle"
        case .category: "folder"
        case .uncategorized: "folder.badge.questionmark"
        case .tag: "tag"
        case .untagged: "tag.slash"
        case .tracker: "antenna.radiowaves.left.and.right"
        case .server: "server.rack"
        case .open: "arrow.up.forward.app"
        case .reveal: "folder.badge.magnifyingglass"
        case .addFile: "doc.badge.plus"
        case .addLink: "link.badge.plus"
        case .start: "play"
        case .stop: "stop"
        case .forceStart: "forward"
        case .delete: "trash"
        case .queueTop: "arrow.up.to.line"
        case .queueUp: "chevron.up"
        case .queueDown: "chevron.down"
        case .queueBottom: "arrow.down.to.line"
        case .altSpeed: "tortoise"
        case .serverSettings: "slider.horizontal.3"
        case .inspector: "sidebar.right"
        case .detailsBottom: "rectangle.bottomhalf.inset.filled"
        case .recheck: "checkmark.shield"
        case .reannounce: "megaphone"
        case .location: "folder.badge.gearshape"
        case .rename: "pencil"
        case .copy: "doc.on.doc"
        case .limits: "speedometer"
        case .sequential: "list.number"
        case .settings: "gearshape"
        }
    }

    /// Symbol used by the colorful set (filled where a filled variant exists).
    var filled: String {
        switch self {
        case .all: "square.grid.2x2.fill"
        case .downloading: "arrow.down.circle.fill"
        case .seeding: "arrow.up.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .stopped: "stop.circle.fill"
        case .active: "bolt.circle.fill"
        case .inactive: "moon.zzz.fill"
        case .stalled: "hourglass.circle.fill"
        case .checking: "arrow.triangle.2.circlepath.circle.fill"
        case .moving: "arrow.forward.circle.fill"
        case .errored: "exclamationmark.triangle.fill"
        case .category: "folder.fill"
        case .uncategorized: "folder.fill.badge.questionmark"
        case .tag: "tag.fill"
        case .untagged: "tag.slash.fill"
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .forceStart: "forward.fill"
        case .delete: "trash.fill"
        case .altSpeed: "tortoise.fill"
        case .recheck: "checkmark.shield.fill"
        case .reannounce: "megaphone.fill"
        case .rename: "pencil"
        case .copy: "doc.on.doc.fill"
        case .settings: "gearshape.fill"
        default: outline
        }
    }

    var tint: Color {
        switch self {
        case .all, .server, .serverSettings: Color("IconAll")
        case .downloading, .addFile, .addLink, .location: Color("StatusDownloading")
        case .seeding, .start, .forceStart: Color("StatusSeeding")
        case .completed: Color("IconCompleted")
        case .stopped, .stop: Color("StatusStopped")
        case .active: Color("IconActive")
        case .inactive: Color("IconInactive")
        case .stalled: Color("StatusStalled")
        case .checking, .recheck: Color("StatusChecking")
        case .moving: Color("StatusMoving")
        case .errored, .delete: Color("IconDelete")
        case .category, .uncategorized: Color("IconCategory")
        case .tag, .untagged: Color("IconTag")
        case .tracker, .reannounce: Color("IconTracker")
        case .altSpeed, .limits: Color("IconAltSpeed")
        default: .secondary
        }
    }

    var image: Image { Image(systemName: outline) }
}

extension StatusFilter {
    var symbol: AppSymbol {
        switch self {
        case .all: .all
        case .downloading: .downloading
        case .seeding: .seeding
        case .completed: .completed
        case .stopped: .stopped
        case .active: .active
        case .inactive: .inactive
        case .stalled: .stalled
        case .checking: .checking
        case .moving: .moving
        case .errored: .errored
        }
    }

}

/// Renders an `AppSymbol` in the user's chosen icon style.
struct SymbolIcon: View {
    let symbol: AppSymbol
    @AppStorage(SettingsKey.iconStyle) private var style: IconStyle = .outline

    init(_ symbol: AppSymbol) { self.symbol = symbol }

    var body: some View {
        switch style {
        case .outline:
            Image(systemName: symbol.outline)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.primary)
        case .color:
            Image(systemName: symbol.filled)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(symbol.tint)
        }
    }
}

/// `Label` whose icon follows the icon style.
struct SymbolLabel: View {
    let title: LocalizedStringKey
    let symbol: AppSymbol

    init(_ title: LocalizedStringKey, _ symbol: AppSymbol) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label { Text(title) } icon: { SymbolIcon(symbol) }
    }
}
