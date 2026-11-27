import Foundation

/// Status groups shown in the sidebar (same semantics as the qBittorrent WebUI).
public enum StatusFilter: String, Sendable, Hashable, CaseIterable, Codable {
    case all, downloading, seeding, completed, stopped, active, inactive, stalled, checking, moving, errored

    public func matches(_ t: Torrent) -> Bool {
        switch self {
        case .all: return true
        case .downloading: return t.state.isDownloading
        case .seeding: return t.state.isSeeding
        case .completed: return t.state.isCompleted
        case .stopped: return t.state.isStopped
        case .active: return t.isActive
        case .inactive: return !t.isActive
        case .stalled: return t.state.isStalled
        case .checking: return t.state.isChecking
        case .moving: return t.state.isMoving
        case .errored: return t.state.isErrored
        }
    }
}

/// What the sidebar has selected. `category("")` = uncategorized, `tag("")` = untagged,
/// `tracker("")` = torrents without a working tracker.
public enum SidebarFilter: Sendable, Hashable, Codable {
    case status(StatusFilter)
    case category(String)
    case tag(String)
    case tracker(String)

    /// `trackerIndex`: host → hashes (`MainDataStore.hashesByTrackerHost`). Without it the
    /// torrent's current tracker is used.
    public func matches(_ t: Torrent, trackerIndex: [String: Set<String>]? = nil) -> Bool {
        switch self {
        case .status(let s): return s.matches(t)
        case .category(let c): return t.category == c
        case .tag(let tag): return tag.isEmpty ? t.tags.isEmpty : t.tags.contains(tag)
        case .tracker(let host):
            if let trackerIndex { return trackerIndex[host]?.contains(t.hash) ?? false }
            return (t.trackerHost ?? "") == host
        }
    }
}

extension Collection where Element == Torrent {
    /// Case- and diacritic-insensitive name search; every word must match.
    public func filtered(by filter: SidebarFilter, search: String, trackerIndex: [String: Set<String>]? = nil) -> [Torrent] {
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        return self.filter { t in
            guard filter.matches(t, trackerIndex: trackerIndex) else { return false }
            return words.allSatisfy { t.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
