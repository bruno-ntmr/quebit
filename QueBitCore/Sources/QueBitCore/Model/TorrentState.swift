import Foundation

/// Torrent state as reported by qBittorrent. Names follow WebAPI 2.11 (qBittorrent 5.x);
/// the 4.x names `pausedDL` / `pausedUP` are mapped to `stoppedDL` / `stoppedUP`.
public enum TorrentState: Sendable, Hashable {
    case error
    case missingFiles
    case uploading
    case stoppedUP
    case queuedUP
    case stalledUP
    case checkingUP
    case forcedUP
    case allocating
    case downloading
    case metaDL
    case forcedMetaDL
    case stoppedDL
    case queuedDL
    case stalledDL
    case checkingDL
    case forcedDL
    case checkingResumeData
    case moving
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "error": self = .error
        case "missingFiles": self = .missingFiles
        case "uploading": self = .uploading
        case "stoppedUP", "pausedUP": self = .stoppedUP
        case "queuedUP": self = .queuedUP
        case "stalledUP": self = .stalledUP
        case "checkingUP": self = .checkingUP
        case "forcedUP": self = .forcedUP
        case "allocating": self = .allocating
        case "downloading": self = .downloading
        case "metaDL": self = .metaDL
        case "forcedMetaDL": self = .forcedMetaDL
        case "stoppedDL", "pausedDL": self = .stoppedDL
        case "queuedDL": self = .queuedDL
        case "stalledDL": self = .stalledDL
        case "checkingDL": self = .checkingDL
        case "forcedDL": self = .forcedDL
        case "checkingResumeData": self = .checkingResumeData
        case "moving": self = .moving
        default: self = .unknown(rawValue)
        }
    }

    /// Same set as qBittorrent's `TorrentImpl::isDownloading()`.
    public var isDownloading: Bool {
        switch self {
        case .downloading, .metaDL, .forcedMetaDL, .stalledDL, .checkingDL, .stoppedDL, .queuedDL, .forcedDL, .allocating:
            return true
        default: return false
        }
    }

    /// Same set as qBittorrent's `TorrentImpl::isUploading()` (seeding, not stopped).
    public var isSeeding: Bool {
        switch self {
        case .uploading, .stalledUP, .checkingUP, .queuedUP, .forcedUP: return true
        default: return false
        }
    }

    public var isCompleted: Bool {
        switch self {
        case .uploading, .stalledUP, .checkingUP, .stoppedUP, .queuedUP, .forcedUP: return true
        default: return false
        }
    }

    public var isStopped: Bool { self == .stoppedDL || self == .stoppedUP }
    public var isQueued: Bool { self == .queuedDL || self == .queuedUP }
    public var isStalled: Bool { self == .stalledDL || self == .stalledUP }
    public var isChecking: Bool { self == .checkingDL || self == .checkingUP || self == .checkingResumeData }
    public var isErrored: Bool { self == .error || self == .missingFiles }
    public var isMoving: Bool { self == .moving }
    public var isFetchingMetadata: Bool { self == .metaDL || self == .forcedMetaDL }
    public var isForced: Bool { self == .forcedDL || self == .forcedUP || self == .forcedMetaDL }

    /// Coarse bucket used for colour and label in the UI.
    public var kind: Kind {
        switch self {
        case .error, .missingFiles: return .error
        case .downloading, .forcedDL, .metaDL, .forcedMetaDL, .allocating: return .downloading
        case .uploading, .forcedUP, .stalledUP: return .seeding
        case .stalledDL: return .stalled
        case .stoppedDL, .stoppedUP: return .stopped
        case .queuedDL, .queuedUP: return .queued
        case .checkingDL, .checkingUP, .checkingResumeData: return .checking
        case .moving: return .moving
        case .unknown: return .unknown
        }
    }

    public enum Kind: Sendable, Hashable {
        case downloading, seeding, stalled, stopped, queued, checking, moving, error, unknown
    }
}
