import Foundation
import XCTest
@testable import Shuffleboard

/// URLs the sign-in flow asked to open in the browser.
@MainActor
private final class OpenedURLs {
    var urls: [URL] = []
}

/// Login Flow v2 polling in `NextcloudAuth` (#59), against `StubURLProtocol`.
@MainActor
final class LoginFlowTests: XCTestCase {
    private static let success = StubResponse.json(
        #"{"server": "https://cloud.example", "loginName": "rob", "appPassword": "secret"}"#
    )

    override func setUp() {
        StubURLProtocol.reset()
    }

    override func tearDown() {
        StubURLProtocol.reset()
    }

    /// Serves the flow's start request and answers polls from `polls` in order (404 once exhausted).
    private func serve(loginURL: String = "https://cloud.example/login/v2/flow/abc", polls: [StubResponse]) {
        let remaining = Locked(polls)
        StubURLProtocol.handler = { request in
            if request.path.hasSuffix("/index.php/login/v2") {
                return .json("""
                {"poll": {"token": "a+b/c", "endpoint": "https://cloud.example/login/v2/poll"}, "login": "\(loginURL)"}
                """)
            }
            return remaining.withLock { $0.isEmpty ? .status(404) : $0.removeFirst() }
        }
    }

    private func login(
        _ address: String = testServer.absoluteString,
        timeout: TimeInterval = 5,
        opened: @escaping @MainActor @Sendable (URL) -> Void = { _ in }
    ) async throws
        -> (serverURL: URL, loginName: String, appPassword: String) {
        try await NextcloudAuth.loginWithBrowser(
            server: ServerAddress.parse(address).get(),
            session: StubURLProtocol.session(),
            pollInterval: 0.02,
            timeout: timeout,
            openURL: opened
        )
    }

    func testTransientFailuresAreRetriedUntilSignedIn() async throws {
        serve(polls: [StubResponse(error: URLError(.networkConnectionLost)), .status(503), .status(404), Self.success])
        let opened = OpenedURLs()
        let result = try await login { opened.urls.append($0) }

        XCTAssertEqual(result.loginName, "rob")
        XCTAssertEqual(result.appPassword, "secret")
        let openedURLs = opened.urls
        XCTAssertEqual(openedURLs, try [XCTUnwrap(URL(string: "https://cloud.example/login/v2/flow/abc"))])
        let poll = try XCTUnwrap(StubURLProtocol.requests.last { $0.path == "/login/v2/poll" })
        XCTAssertEqual(String(decoding: poll.body, as: UTF8.self), "token=a%2Bb%2Fc")
    }

    func testRefusalIsReported() async {
        serve(polls: [.json(#"{"message": "Access forbidden"}"#, status: 403)])
        do {
            _ = try await login()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AuthError, .refused("Access forbidden"))
            XCTAssertEqual(
                error.localizedDescription,
                "The server didn't allow the sign-in. It said: “Access forbidden”"
            )
        }
    }

    func testNonWebLoginURLIsNeverOpened() async {
        for url in ["file:///etc/passwd", "javascript:alert(1)", "x-custom://open"] {
            serve(loginURL: url, polls: [])
            let opened = OpenedURLs()
            do {
                _ = try await login { opened.urls.append($0) }
                XCTFail("\(url) should be refused")
            } catch {
                XCTAssertEqual(error as? AuthError, .unexpectedReply, url)
            }
            let openedURLs = opened.urls
            XCTAssertTrue(openedURLs.isEmpty, url)
        }
    }

    func testGivesUpWhenTheTokenExpires() async {
        serve(polls: [])
        do {
            _ = try await login(timeout: 0.15)
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? AuthError, .timedOut)
        }
    }

    func testCancellingStopsPolling() async {
        serve(polls: [])
        let session = StubURLProtocol.session()
        let task = Task {
            try await NextcloudAuth.loginWithBrowser(
                server: ServerAddress.parse("cloud.example").get(),
                session: session,
                pollInterval: 0.02,
                openURL: { _ in }
            )
        }
        await sleep(seconds: 0.1)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
    }

    // MARK: - Explaining failures (#215)

    private static let status = #"""
    {"installed": true, "maintenance": false, "needsDbUpgrade": false, "version": "31.0.4.1",
     "versionstring": "31.0.4", "edition": "", "productname": "Nextcloud", "extendedSupport": false}
    """#
    private static let html = StubResponse(status: 200, body: Data("<html><body>Welcome</body></html>".utf8))

    /// Signs in to `address` with the stub answering the flow's start and `status.php`; returns the failure.
    private func failure(
        _ address: String = "cloud.example",
        start: StubResponse,
        status: StubResponse = .status(404),
        file: StaticString = #filePath,
        line: UInt = #line
    ) async
        -> AuthError? {
        StubURLProtocol.handler = { request in
            switch request.path {
            case let path where path.hasSuffix("/index.php/login/v2"): start
            case let path where path.hasSuffix("/status.php"): status
            default: .status(404)
            }
        }
        do {
            _ = try await login(address)
            XCTFail("expected a failure", file: file, line: line)
            return nil
        } catch {
            guard let error = error as? AuthError else {
                XCTFail("not an AuthError: \(error)", file: file, line: line)
                return nil
            }
            return error
        }
    }

    private var askedForStatus: Bool {
        StubURLProtocol.requests.contains { $0.path.hasSuffix("/status.php") }
    }

    func testAServerThatCantBeFoundIsNamed() async {
        let error = await failure(start: StubResponse(error: URLError(.cannotFindHost)))
        XCTAssertEqual(error, .cannotReach(server: "cloud.example"))
        XCTAssertEqual(
            error?.localizedDescription,
            "Couldn't reach cloud.example. Check the address and your connection."
        )
        XCTAssertFalse(askedForStatus, "nothing to ask when the server can't be reached")

        let refused = await failure(
            "cloud.example:8443/nextcloud",
            start: StubResponse(error: URLError(.cannotConnectToHost))
        )
        XCTAssertEqual(refused, .cannotReach(server: "cloud.example:8443"))
    }

    func testSomethingThatIsntNextcloudIsExplained() async {
        // A web server with nothing at those paths, a captive portal answering every request with its page, and a
        // JSON API that isn't status.php.
        let cases: [(StubResponse, StubResponse)] = [
            (.status(404), .status(404)),
            (Self.html, Self.html),
            (.json(#"{"error": "not found"}"#, status: 404), .json(#"{"status": "ok", "installed": true}"#)),
            (.status(405), .json("[]")),
        ]
        for (start, status) in cases {
            let error = await failure(start: start, status: status)
            XCTAssertEqual(error, .notNextcloud(server: "cloud.example"), "\(start.status), \(status.status)")
        }
        let error = await failure("cloud.example:8443", start: .status(404))
        XCTAssertEqual(error?.localizedDescription, """
        No Nextcloud server was found at this address. If yours is in a sub-folder, include it, for example \
        cloud.example:8443/nextcloud.
        """)
        XCTAssertTrue(askedForStatus)
    }

    func testTheProbeLooksAtTheSubFolderTyped() async throws {
        _ = await failure("https://cloud.example/nextcloud/apps/deck/board/3", start: .status(404))
        let paths = StubURLProtocol.requests.map(\.path)
        XCTAssertEqual(paths, ["/nextcloud/index.php/login/v2", "/nextcloud/status.php"])
        let probe = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(probe.method, "GET")
        XCTAssertNil(probe.header("Authorization"), "status.php is asked without credentials")
    }

    func testMaintenanceModeIsExplained() async {
        let status = Self.status.replacingOccurrences(of: #""maintenance": false"#, with: #""maintenance": true"#)
        let error = await failure(start: .status(503), status: .json(status, status: 503))
        XCTAssertEqual(error, .maintenance)
        XCTAssertEqual(error?.localizedDescription, "The server is in maintenance mode. Try again later.")
    }

    /// What a real server in maintenance mode answered (see `StubResponse.maintenance`): the reply to starting the
    /// flow says so itself, so status.php isn't needed.
    func testMaintenanceModeIsRecognisedFromTheReplyToStartingTheFlow() async throws {
        StubURLProtocol.handler = StubResponse.maintenance
        do {
            _ = try await login("cloud.example")
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? AuthError, .maintenance)
        }
        XCTAssertFalse(askedForStatus, "the reply said so")
    }

    func testMaintenanceModeIsRecognisedWhenStatusCantBeRead() async {
        // A proxy that blocks status.php, or a status.php that can't be reached.
        let start = StubResponse.maintenance(path: "/index.php/login/v2")
        for status in [StubResponse.status(403), StubResponse(error: URLError(.timedOut)), Self.html] {
            let error = await failure(start: start, status: status)
            XCTAssertEqual(error, .maintenance, "\(status.status)")
        }
    }

    func testA503WithoutTheHeaderStillAsksStatus() async {
        let error = await failure(start: .status(503), status: .maintenance(path: "/status.php"))
        XCTAssertEqual(error, .maintenance)
        XCTAssertTrue(askedForStatus)

        let down = await failure(start: .status(503), status: .json(Self.status))
        XCTAssertEqual(down, .serverStatus(503), "not maintenance unless the server says so")
    }

    func testStatusIsReadLeniently() async {
        for flag in [#""true""#, "1", #""1""#] {
            let status = #"{"installed": "true", "maintenance": \#(flag), "version": "30.0.1.2"}"#
            let error = await failure(start: .status(503), status: .json(status))
            XCTAssertEqual(error, .maintenance, flag)
        }
        let notInstalled = await failure(
            start: .status(503),
            status: .json(#"{"installed": false, "maintenance": false, "versionstring": "31.0.0"}"#)
        )
        XCTAssertEqual(notInstalled, .notInstalled)
    }

    func testCertificateFailuresSayWhatToDo() async {
        for code in [URLError.Code.serverCertificateUntrusted, .serverCertificateHasUnknownRoot] {
            let error = await failure(start: StubResponse(error: URLError(code)))
            XCTAssertEqual(error, .untrustedCertificate(server: "cloud.example"))
            let text = error?.localizedDescription ?? ""
            XCTAssertTrue(text.hasPrefix("This Mac doesn't trust the certificate of cloud.example."), text)
            XCTAssertTrue(text.contains("Shuffleboard only connects over trusted HTTPS."), text)
            XCTAssertTrue(text.contains("Keychain Access"), text)
        }
        for code in [URLError.Code.serverCertificateHasBadDate, .serverCertificateNotYetValid] {
            let error = await failure(start: StubResponse(error: URLError(code)))
            XCTAssertEqual(error, .certificateOutOfDate(server: "cloud.example"))
        }
        let tls = await failure(start: StubResponse(error: URLError(.secureConnectionFailed)))
        XCTAssertEqual(tls, .secureConnectionFailed(server: "cloud.example"))
        XCTAssertFalse(askedForStatus)
    }

    func testTypedHTTPThatDoesntAnswerOverHTTPSIsExplained() async throws {
        for code in [URLError.Code.cannotConnectToHost, .secureConnectionFailed, .timedOut] {
            let error = await failure("http://cloud.example:8080/cloud", start: StubResponse(error: URLError(code)))
            XCTAssertEqual(error, .needsHTTPS(address: "https://cloud.example:8080/cloud"), "\(code)")
            XCTAssertTrue(
                error?.localizedDescription.hasPrefix(
                    "Shuffleboard needs HTTPS, but the server didn't answer at https://cloud.example:8080/cloud."
                ) == true,
                error?.localizedDescription ?? ""
            )
        }
        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.path, "/cloud/index.php/login/v2", "sent over HTTPS to the same place")
        // A name that doesn't exist is that, whatever the scheme.
        let typo = await failure("http://clod.example", start: StubResponse(error: URLError(.cannotFindHost)))
        XCTAssertEqual(typo, .cannotReach(server: "clod.example"))
    }

    func testAServerWithoutLoginFlowV2IsExplained() async {
        // An old server's 404, and a proxy that answers the flow with its own sign-in page.
        for start in [StubResponse.status(404), Self.html, .status(401), .status(403)] {
            let error = await failure(start: start, status: .json(Self.status))
            XCTAssertEqual(error, .loginFlowUnavailable(version: "31.0.4"), "\(start.status)")
        }
        let error = await failure(start: .status(404), status: .json(Self.status))
        let text = error?.localizedDescription ?? ""
        XCTAssertTrue(text.contains("version 31.0.4"), text)
        XCTAssertTrue(text.contains("too old"), text)
        XCTAssertTrue(text.contains("proxy"), text)
        // A version that isn't a version is left out of the message.
        let odd = await failure(start: .status(404), status: .json(#"{"installed": true, "version": "<b>1</b>"}"#))
        XCTAssertEqual(odd, .loginFlowUnavailable(version: nil))
    }

    func testAServerProblemDuringTheStartIsExplained() async {
        let error = await failure(start: .status(500), status: .json(Self.status))
        XCTAssertEqual(error, .serverStatus(500))
        XCTAssertEqual(error?.localizedDescription, "The server had a problem (500). Try again in a moment.")
        let throttled = await failure(start: .status(429), status: .json(Self.status))
        XCTAssertEqual(throttled, .serverStatus(429))
    }

    func testOtherNetworkFailuresUseTheirOwnWords() async {
        let error = await failure(start: StubResponse(error: URLError(.notConnectedToInternet)))
        // URLSession adds details to the error, so compare its code.
        guard case let .network(urlError)? = error else { return XCTFail("got \(String(describing: error))") }
        XCTAssertEqual(urlError.code, .notConnectedToInternet)
        XCTAssertEqual(error?.localizedDescription, "This Mac isn't connected to the internet.")
    }

    func testAnUnreadableReplyAfterSigningInIsExplained() async {
        serve(polls: [.json(#"{"server": "javascript:alert(1)", "loginName": "rob", "appPassword": "x"}"#)])
        do {
            _ = try await login()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AuthError, .unexpectedReply)
        }
        serve(polls: [.json("<html></html>", status: 200)])
        do {
            _ = try await login()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AuthError, .unexpectedReply)
        }
        serve(polls: [.status(400)])
        do {
            _ = try await login()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AuthError, .refusedWithStatus(400))
        }
    }

    func testASignInThatWorksDoesntAskForTheStatus() async throws {
        serve(polls: [Self.success])
        _ = try await login()
        XCTAssertFalse(askedForStatus)
    }

    func testAStatusFromSomewhereElseIsntBelieved() throws {
        let asked = try XCTUnwrap(URL(string: "https://cloud.example/status.php"))
        let data = Data(Self.status.utf8)
        for answered in ["https://portal.example/status.php", "https://cloud.example:8443/status.php"] {
            let response = try XCTUnwrap(HTTPURLResponse(
                url: XCTUnwrap(URL(string: answered)),
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ))
            XCTAssertNil(ServerStatus(data, response: response, requestedURL: asked), answered)
        }
        let same = try XCTUnwrap(HTTPURLResponse(url: asked, statusCode: 200, httpVersion: nil, headerFields: nil))
        let status = try XCTUnwrap(ServerStatus(data, response: same, requestedURL: asked))
        XCTAssertTrue(status.installed)
        XCTAssertFalse(status.maintenance)
        XCTAssertEqual(status.productName, "Nextcloud")
        XCTAssertEqual(status.version, "31.0.4")
    }

    // MARK: - The sign-in screen (#215)

    /// An app with no account, whose browser opens go to `opened`.
    private func makeApp(opened: OpenedURLs) -> AppState {
        let app = AppState(
            credentialStore: InMemoryCredentialStore(),
            session: StubURLProtocol.session(),
            openURL: { opened.urls.append($0) }
        )
        app.loginPollInterval = 0.02
        return app
    }

    func testAFailedSignInIsShownAndReadOut() async throws {
        StubURLProtocol.handler = { _ in StubResponse(error: URLError(.cannotFindHost)) }
        let app = makeApp(opened: OpenedURLs())
        var announced: [String] = []
        app.announce = { announced.append($0) }

        try await app.loginWithBrowser(ServerAddress.parse("clod.example").get())

        let message = "Couldn't reach clod.example. Check the address and your connection."
        XCTAssertEqual(app.errorMessage, message)
        XCTAssertEqual(announced, [message])
        XCTAssertFalse(app.isLoading)
        XCTAssertNil(app.pendingSignIn)
    }

    func testWhileWaitingTheSignInPageCanBeOpenedAgain() async throws {
        serve(polls: [])
        let opened = OpenedURLs()
        let app = makeApp(opened: opened)
        try app.startBrowserLogin(ServerAddress.parse("https://cloud.example/nextcloud/apps/deck").get())
        await waitUntil { app.pendingSignIn?.pageURL != nil }

        XCTAssertEqual(app.pendingSignIn?.server, "cloud.example/nextcloud")
        let page = try XCTUnwrap(URL(string: "https://cloud.example/login/v2/flow/abc"))
        XCTAssertEqual(app.pendingSignIn?.pageURL, page)
        app.reopenSignInPage()
        XCTAssertEqual(opened.urls, [page, page])

        app.cancelLogin()
        XCTAssertNil(app.pendingSignIn)
        XCTAssertFalse(app.isLoading)
        XCTAssertNil(app.errorMessage, "cancelling isn't a failure")
        app.reopenSignInPage()
        XCTAssertEqual(opened.urls.count, 2, "nothing to open once cancelled")
    }

    func testTheAccountIsTheServerThatAnswered() async throws {
        // Typed one name; the server says it's another (a canonical name, or a sub-folder the user left out).
        StubURLProtocol.handler = { request in
            switch request.path {
            case "/index.php/login/v2":
                .json("""
                {"poll": {"token": "t", "endpoint": "https://cloud.example/login/v2/poll"},
                 "login": "https://cloud.example/login/v2/flow/abc"}
                """)
            case "/login/v2/poll":
                .json(#"{"server": "https://Other.example/nextcloud", "loginName": "rob", "appPassword": "s"}"#)
            default:
                .json("[]")
            }
        }
        let app = makeApp(opened: OpenedURLs())
        try await app.loginWithBrowser(ServerAddress.parse("cloud.example").get())

        XCTAssertNil(app.errorMessage)
        XCTAssertTrue(app.isLoggedIn)
        XCTAssertEqual(app.activeAccount?.serverName, "other.example/nextcloud")
        XCTAssertEqual(app.activeAccount?.id, "rob@other.example/nextcloud")
        XCTAssertEqual(app.accounts.map(\.id), ["rob@other.example/nextcloud"])
    }
}
