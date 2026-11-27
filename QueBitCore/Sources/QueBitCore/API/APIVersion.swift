import Foundation

/// WebAPI version, e.g. "2.11.2" (qBittorrent 5.0.0).
public struct APIVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(_ major: Int, _ minor: Int, _ patch: Int = 0) {
        self.major = major; self.minor = minor; self.patch = patch
    }

    public init?(string: String) {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            .split(separator: ".").map { Int($0) }
        guard parts.count >= 2, let ma = parts[0], let mi = parts[1] else { return nil }
        self.init(ma, mi, parts.count > 2 ? (parts[2] ?? 0) : 0)
    }

    public static func < (a: APIVersion, b: APIVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    /// qBittorrent 5.0 renamed pause/resume to stop/start.
    public var usesStopStart: Bool { self >= APIVersion(2, 11, 0) }
}
