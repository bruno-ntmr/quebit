import SwiftUI
import QueBitCore

/// Locale-aware formatting. Everything respects the app language (ru/en).
enum Fmt {
    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file))
    }

    /// Empty for 0 unless `showZero` (table cells stay clean, totals always show a value).
    static func speed(_ bytesPerSecond: Int64, showZero: Bool = false) -> String {
        guard bytesPerSecond > 0 || showZero else { return "" }
        return String(localized: "\(bytes(bytesPerSecond))/s", comment: "Transfer speed, e.g. 1.2 MB/s")
    }

    /// Speed limit: 0 or less means unlimited.
    static func limit(_ bytesPerSecond: Int64) -> String {
        bytesPerSecond > 0 ? speed(bytesPerSecond) : "∞"
    }

    static func eta(_ seconds: Int?) -> String {
        guard let seconds else { return "∞" }
        return duration(TimeInterval(seconds))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }

    static func percent(_ fraction: Double) -> String {
        let clamped = min(max(fraction, 0), 1)
        if clamped >= 1 { return 1.0.formatted(.percent.precision(.fractionLength(0))) }
        return clamped.formatted(.percent.precision(.fractionLength(1)))
    }

    static func ratio(_ value: Double) -> String {
        value < 0 ? "∞" : value.formatted(.number.precision(.fractionLength(2)))
    }

    static var isoDates: Bool { UserDefaults.standard.bool(forKey: SettingsKey.isoDates) }

    private static let isoShort: DateFormatter = iso("yyyy-MM-dd HH:mm")
    private static let isoLong: DateFormatter = iso("yyyy-MM-dd HH:mm:ss")
    private static func iso(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    /// Compact numeric date for table cells: "28.10.26 20:52" (order follows the locale), or ISO "2026-10-28 20:52".
    static func shortDate(_ date: Date?) -> String {
        guard let date else { return "" }
        if isoDates { return isoShort.string(from: date) }
        return date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits)
                                .hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
    }

    static func date(_ date: Date?) -> String {
        guard let date else { return "" }
        if isoDates { return isoLong.string(from: date) }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func peers(connected: Int, total: Int) -> String {
        "\(connected) (\(total))"
    }
}

extension TorrentState.Kind {
    var color: Color {
        switch self {
        case .downloading: Color.download
        case .seeding: Color("StatusSeeding")
        case .stalled: Color("StatusStalled")
        case .stopped: Color("StatusStopped")
        case .queued: Color("StatusQueued")
        case .checking: Color("StatusChecking")
        case .moving: Color("StatusMoving")
        case .error: Color("StatusError")
        case .unknown: .secondary
        }
    }
}

extension TorrentState {
    var title: LocalizedStringKey {
        switch self {
        case .downloading, .forcedDL: "Downloading"
        case .metaDL, .forcedMetaDL: "Fetching metadata"
        case .allocating: "Allocating"
        case .uploading, .forcedUP, .stalledUP: "Seeding"
        case .stalledDL: "Stalled"
        case .stoppedDL, .stoppedUP: "Stopped"
        case .queuedDL, .queuedUP: "Queued"
        case .checkingDL, .checkingUP: "Checking"
        case .checkingResumeData: "Checking resume data"
        case .moving: "Moving"
        case .error: "Error"
        case .missingFiles: "Missing files"
        case .unknown: "Unknown"
        }
    }
}

/// Non-optional sort keys for `Table` columns.
nonisolated extension Torrent {
    var etaSortKey: Int { eta ?? Int.max }
    var addedSortKey: Date { addedOn ?? .distantPast }
    var completedSortKey: Date { completedOn ?? .distantPast }
    var queueSortKey: Int { queuePosition ?? Int.max }
    var tagsText: String { tags.joined(separator: ", ") }
    /// Connected first, then the swarm total shown in parentheses ("0 (422)").
    var seedsSortKey: Int64 { Int64(connectedSeeds) << 32 | Int64(max(totalSeeds, 0)) }
    var peersSortKey: Int64 { Int64(connectedLeechers) << 32 | Int64(max(totalLeechers, 0)) }
    var statusSortKey: Int {
        switch state.kind {
        case .downloading: 0
        case .stalled: 1
        case .checking: 2
        case .moving: 3
        case .queued: 4
        case .seeding: 5
        case .stopped: 6
        case .error: 7
        case .unknown: 8
        }
    }
}

extension QBitError {
    var userMessage: String {
        switch self {
        case .invalidCredentials: String(localized: "Invalid username or password.")
        case .banned: String(localized: "Too many failed login attempts. The server temporarily blocked this address.")
        case .forbidden: String(localized: "Access denied by the server.")
        case .notFound(let what): String(localized: "Not found: \(what)")
        case .badRequest(let msg): msg.isEmpty ? String(localized: "The server rejected the request.") : msg
        case .conflict(let msg): msg.isEmpty ? String(localized: "The operation conflicts with the current state.") : msg
        case .unsupportedMediaType(let msg): msg.isEmpty ? String(localized: "The torrent file is not valid.") : msg
        case .http(let status, _): String(localized: "Server error (HTTP \(status)).")
        case .invalidResponse: String(localized: "Unexpected response from the server.")
        case .decoding: String(localized: "Could not read the server response.")
        case .transport(let msg): msg
        case .offline: String(localized: "No network connection. If the server is on your local network, allow QueBit in System Settings › Privacy & Security › Local Network.")
        case .invalidURL: String(localized: "The server address is not valid.")
        case .unsupported: String(localized: "This server does not support this operation.")
        }
    }
}

func userMessage(for error: Error) -> String {
    if let e = error as? QBitError { return e.userMessage }
    return error.localizedDescription
}
