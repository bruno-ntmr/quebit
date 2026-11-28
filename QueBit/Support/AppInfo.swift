import Foundation

/// Version info baked into the bundle. Release builds get the version from the git tag and the
/// build number and commit from CI (see .github/workflows/release.yml).
enum AppInfo {
    private static func value(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }

    /// "0.1.0"
    static var version: String { value("CFBundleShortVersionString") ?? "0.0.0" }
    /// Build number (commit count on main).
    static var build: String { value("CFBundleVersion") ?? "0" }
    /// Short commit hash, or "dev" for local builds.
    static var commit: String { value("QBGitCommit") ?? "dev" }
    static var repository: URL { URL(string: value("QBRepositoryURL") ?? "https://github.com/bruno-ntmr/quebit")! }
    static var releases: URL { repository.appending(path: "releases") }

    #if DEBUG
    static let isDebug = true
    #else
    static let isDebug = false
    #endif

    /// "0.1.0 (42)" — what the About window and Settings show.
    static var versionLabel: String { "\(version) (\(build))" }

    /// "QueBit 0.1.0 (42, a1b2c3d)" for copying into bug reports.
    static var fullDescription: String {
        "QueBit \(version) (\(build), \(commit)\(isDebug ? ", debug" : ""))"
    }
}
