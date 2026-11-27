import Foundation

/// Errors from the qBittorrent WebAPI. User-facing, localized texts live in the app
/// (see `QBitError+Localized.swift` there) so the core stays resource-free.
public enum QBitError: Error, Sendable, Equatable {
    /// Login rejected ("Fails.").
    case invalidCredentials
    /// HTTP 403 on login: too many failed attempts, IP is banned for a while.
    case banned
    /// HTTP 403 after re-login: the session could not be restored.
    case forbidden
    case notFound(String)
    case badRequest(String)
    case conflict(String)
    case unsupportedMediaType(String)
    case http(status: Int, body: String)
    case invalidResponse
    case decoding(String)
    case transport(String)
    /// URLError.notConnectedToInternet: on macOS 15+ also what a denied Local Network permission looks like.
    case offline
    case invalidURL
    /// The server type does not support this operation.
    case unsupported
}
