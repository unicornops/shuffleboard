import AppKit
import Foundation

/// Obtains an app password from Nextcloud with Login Flow v2: the user signs in (including 2FA) in the browser.
/// See: https://docs.nextcloud.com/server/latest/developer_manual/client_apis/LoginFlow/index.html
enum NextcloudAuth {

    // MARK: - Login Flow v2 (browser) – supports 2FA

    /// Login Flow v2: open browser for user to sign in (including 2FA), then poll for app password.
    /// Returns (serverURL, loginName, appPassword). Use this when the user has 2FA enabled.
    ///
    /// If the flow can't be started, the server's `status.php` is read to say why (#215): no server there, not a
    /// Nextcloud server, in maintenance mode, or one without Login Flow v2. It is only read after a failure, so a
    /// sign-in that works costs no extra request; a server that says it's in maintenance mode on its reply (see
    /// `HTTPURLResponse.isMaintenanceMode`) needs no second request either. Every failure is an `AuthError`.
    ///
    /// Polling keeps going through transient failures (network drops, sleep/wake, 5xx) until the
    /// 20-minute login token expires. Cancelling the calling task stops it with `CancellationError`.
    static func loginWithBrowser(
        server: ServerAddress,
        session: URLSession = .shared,
        pollInterval: TimeInterval = 2,
        timeout: TimeInterval = 20 * 60,
        openURL: @escaping @MainActor @Sendable (URL) -> Void = { url in _ = NSWorkspace.shared.open(url) }
    ) async throws
        -> (serverURL: URL, loginName: String, appPassword: String) {
        let flow = try await startFlow(on: server, session: session)
        let loginURL = flow.login
        await openURL(loginURL)

        var pollRequest = URLRequest(url: flow.poll)
        pollRequest.httpMethod = "POST"
        pollRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        pollRequest.httpBody = Data("token=\(formEncoded(flow.token))".utf8)

        let decoder = JSONDecoder()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))

            let pollData: Data
            let pollResponse: URLResponse
            do {
                (pollData, pollResponse) = try await session.data(for: pollRequest)
            } catch {
                try Task.checkCancellation()
                continue // Transient network failure: try again on the next poll.
            }
            guard let pollHttp = pollResponse as? HTTPURLResponse else { continue }

            switch pollHttp.statusCode {
            case 200:
                guard let credentials = try? decoder.decode(LoginV2PollResponse.self, from: pollData),
                      let serverURL = webURL(credentials.server) else { throw AuthError.unexpectedReply }
                return (serverURL, credentials.loginName, credentials.appPassword)

            case 404, 500 ... 599:
                continue // 404: not signed in yet. 5xx: server hiccup.

            default:
                if let err = try? decoder.decode(LoginV2PollError.self, from: pollData) {
                    throw AuthError.refused(err.message)
                }
                throw AuthError.refusedWithStatus(pollHttp.statusCode)
            }
        }
        throw AuthError.timedOut
    }

    /// Where to sign in, and where and with what to poll.
    private struct Flow {
        let login: URL
        let poll: URL
        let token: String
    }

    /// Starts Login Flow v2 on `server`, or throws an `AuthError` saying why it couldn't be.
    private static func startFlow(on server: ServerAddress, session: URLSession) async throws -> Flow {
        let loginV2URL = server.url
            .appendingPathComponent("index.php")
            .appendingPathComponent("login")
            .appendingPathComponent("v2")
        var request = URLRequest(url: loginV2URL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled {
                throw error
            }
            if let problem = AuthError(connecting: error, to: server) {
                throw problem
            }
            throw await diagnose(server, status: nil, session: session)
        }
        let http = response as? HTTPURLResponse
        // Nextcloud says so on the reply itself, so this needs no `status.php`, which a proxy may not pass on.
        if http?.isMaintenanceMode == true {
            throw AuthError.maintenance
        }
        let status = http?.statusCode
        guard status == 200,
              let start = try? JSONDecoder().decode(LoginV2InitResponse.self, from: data) else {
            throw await diagnose(server, status: status, session: session)
        }
        // Both URLs come from the server: only ever open or post to web URLs.
        guard let loginURL = webURL(start.login), let pollURL = webURL(start.poll.endpoint) else {
            throw AuthError.unexpectedReply
        }
        return Flow(login: loginURL, poll: pollURL, token: start.poll.token)
    }

    /// Why Login Flow v2 couldn't be started on `server`, which answered with `status` (nil: an unreadable
    /// reply), going by what its `status.php` says.
    private static func diagnose(_ server: ServerAddress, status: Int?, session: URLSession) async -> AuthError {
        guard let found = await ServerStatus.read(at: server.url, session: session) else {
            return .notNextcloud(server: server.server)
        }
        if !found.installed {
            return .notInstalled
        }
        if found.maintenance {
            return .maintenance
        }
        switch status {
        case let code? where code == 429 || (500 ... 599).contains(code):
            return .serverStatus(code)

        default:
            // 404 from an old server, or a proxy that blocks or answers for the flow.
            return .loginFlowUnavailable(version: found.version)
        }
    }

    /// Parses `string` as an http(s) URL with a host, or returns nil.
    private static func webURL(_ string: String) -> URL? {
        guard let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Percent-encodes a value for an `application/x-www-form-urlencoded` body.
    private static func formEncoded(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private struct LoginV2InitResponse: Decodable {
        let poll: Poll
        let login: String
        struct Poll: Decodable {
            let token: String
            let endpoint: String
        }
    }

    private struct LoginV2PollResponse: Decodable {
        let server: String
        let loginName: String
        let appPassword: String
    }

    private struct LoginV2PollError: Decodable {
        let message: String
    }
}

// MARK: - ServerStatus

/// What a server's `status.php` says about it: an unauthenticated, documented request every Nextcloud server answers
/// with JSON such as `{"installed": true, "maintenance": false, "version": "31.0.4.1", "productname": "Nextcloud"}`.
struct ServerStatus: Equatable, Sendable {
    let installed: Bool
    let maintenance: Bool
    let productName: String?
    /// e.g. "31.0.4"; nil if the server didn't say.
    let version: String?

    /// Reads `status.php` at `serverURL`; nil if there is no Nextcloud server there (or it couldn't be reached).
    static func read(at serverURL: URL, session: URLSession) async -> Self? {
        let url = serverURL.appendingPathComponent("status.php")
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let reply = try? await session.data(for: request) else { return nil }
        return Self(reply.0, response: reply.1, requestedURL: url)
    }

    /// The status in `data`, if it is JSON that looks like `status.php`'s and came from the server asked. A
    /// captive portal or a sign-in proxy answers with a page of its own (often after redirecting elsewhere), which
    /// says nothing about the server.
    init?(_ data: Data, response: URLResponse, requestedURL: URL) {
        if let answered = response.url, !Self.sameOrigin(answered, requestedURL) {
            return nil
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.version != nil || reply.versionString != nil else { return nil }
        self.installed = reply.installed
        self.maintenance = reply.maintenance
        self.productName = reply.productName
        // Only digits and dots: it is shown in a message.
        let version = reply.versionString ?? reply.version
        self.version = version.flatMap { $0.allSatisfy { ($0.isASCII && $0.isNumber) || $0 == "." } ? $0 : nil }
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && lhs.port == rhs.port
    }

    /// Read leniently: servers and proxies have sent flags as booleans, numbers or strings.
    private struct Reply: Decodable {
        let installed: Bool
        let maintenance: Bool
        let version: String?
        let versionString: String?
        let productName: String?

        enum CodingKeys: String, CodingKey {
            case installed, maintenance, version
            case versionString = "versionstring"
            case productName = "productname"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.installed = try Self.flag(container, .installed)
            self.maintenance = (try? Self.flag(container, .maintenance)) ?? false
            self.version = try? container.decode(String.self, forKey: .version)
            self.versionString = try? container.decode(String.self, forKey: .versionString)
            self.productName = try? container.decode(String.self, forKey: .productName)
        }

        /// A flag as a boolean, a number or a string; throws if it's missing or none of those.
        private static func flag(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Bool {
            if let value = try? container.decode(Bool.self, forKey: key) {
                return value
            }
            if let value = try? container.decode(Int.self, forKey: key) {
                return value != 0
            }
            switch try container.decode(String.self, forKey: key).lowercased() {
            case "true", "1":
                return true

            case "false", "0":
                return false

            default:
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Not a flag")
            }
        }
    }
}

// MARK: - AuthError

/// Why signing in didn't work (#215). `FailureReason.text(for:)` puts each into words.
enum AuthError: LocalizedError, Equatable {
    /// The server's name couldn't be looked up, or nothing answered there.
    case cannotReach(server: String)
    /// The address was typed with `http://`, and the server didn't answer over HTTPS.
    case needsHTTPS(address: String)
    /// This Mac doesn't trust the server's certificate.
    case untrustedCertificate(server: String)
    /// The server's certificate has expired or isn't valid yet.
    case certificateOutOfDate(server: String)
    /// TLS failed for another reason (often: no HTTPS on that port).
    case secureConnectionFailed(server: String)
    /// Some other network failure, such as no internet connection.
    case network(URLError)
    /// Something answered, but not a Nextcloud server.
    case notNextcloud(server: String)
    case notInstalled
    case maintenance
    /// A Nextcloud server, but Login Flow v2 couldn't be started: too old, or blocked by a proxy.
    case loginFlowUnavailable(version: String?)
    /// A Nextcloud server that failed to start the flow (5xx, or 429 when it's throttling).
    case serverStatus(Int)
    /// The server's reply to the flow didn't make sense (no web URLs, or no credentials).
    case unexpectedReply
    /// The server refused the sign-in, with its own explanation.
    case refused(String)
    /// The server refused the sign-in without one.
    case refusedWithStatus(Int)
    case timedOut

    /// The problem for `error`, from connecting to `server`; nil if it isn't about connecting, and the server's
    /// reply is worth a closer look.
    init?(connecting error: URLError, to server: ServerAddress) {
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed:
            self = .cannotReach(server: server.server)

        case .cannotConnectToHost, .timedOut, .networkConnectionLost, .secureConnectionFailed:
            if server.upgradedFromHTTP {
                self = .needsHTTPS(address: "https://\(server.displayName)")
            } else if error.code == .secureConnectionFailed {
                self = .secureConnectionFailed(server: server.server)
            } else {
                self = .cannotReach(server: server.server)
            }

        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot:
            self = .untrustedCertificate(server: server.server)

        case .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            self = .certificateOutOfDate(server: server.server)

        case .badServerResponse, .cannotParseResponse, .cannotDecodeRawData, .cannotDecodeContentData,
             .zeroByteResource:
            return nil

        default:
            self = .network(error)
        }
    }

    var errorDescription: String? {
        FailureReason.text(for: self)
    }
}
