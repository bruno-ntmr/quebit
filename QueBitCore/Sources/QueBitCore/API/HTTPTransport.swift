import Foundation

/// Sends a request and returns body + response. Abstracted so tests can stub the server.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSession`-based transport. Each client gets its own ephemeral session; cookies are
/// handled manually by `QBitClient`, so sessions of different servers never mix.
///
/// The `URLSessionDelegate` lives in a separate object with no back-reference to the transport:
/// `URLSession` retains its delegate strongly until invalidated, so making the transport its own
/// delegate would create a retain cycle and leak the session on every reconnect / connection test.
public final class URLSessionTransport: HTTPTransport, Sendable {
    private let session: URLSession

    public init(baseURL: URL, trustSelfSigned: Bool = false, timeout: TimeInterval = 15) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let delegate = TrustDelegate(host: baseURL.host(), trustSelfSigned: trustSelfSigned)
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw QBitError.invalidResponse }
            return (data, http)
        } catch let error as QBitError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .notConnectedToInternet {
            throw QBitError.offline
        } catch {
            throw QBitError.transport(error.localizedDescription)
        }
    }
}

private final class TrustDelegate: NSObject, URLSessionDelegate, Sendable {
    private let host: String?
    private let trustSelfSigned: Bool

    init(host: String?, trustSelfSigned: Bool) {
        self.host = host
        self.trustSelfSigned = trustSelfSigned
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard trustSelfSigned,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == host,
              let trust = challenge.protectionSpace.serverTrust
        else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}
