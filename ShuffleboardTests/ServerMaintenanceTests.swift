import Foundation
import XCTest
@testable import Shuffleboard

/// The app against the test server in maintenance mode (#215). `scripts/e2e/test.sh maintenance` creates an app
/// password for alice, turns maintenance mode on, runs only these tests and turns it off again, even if they fail.
/// Skipped anywhere else (they need `E2E_MAINTENANCE_APP_PASSWORD`), so they never run while other tests need the
/// server to answer.
@MainActor
final class ServerMaintenanceTests: XCTestCase {
    private var server: TestServer!
    /// alice's app password, made before maintenance mode was turned on: a server in maintenance mode makes none.
    private var appPassword: String!
    private var session: URLSession!

    override func setUp() async throws {
        server = try TestServer.require()
        guard let password = ProcessInfo.processInfo.environment["E2E_MAINTENANCE_APP_PASSWORD"],
              !password.isEmpty else {
            throw XCTSkip("Not in maintenance mode: run scripts/e2e/test.sh maintenance")
        }
        appPassword = password
        session = URLSession(configuration: .ephemeral)
    }

    private var credentials: Credentials {
        Credentials(serverURL: server.url, username: TestServer.alice, appPassword: appPassword)
    }

    /// Deck's API (index.php) and the OCS APIs both say so, rather than giving a status or "Service unavailable".
    func testEveryRequestSaysTheServerIsInMaintenance() async throws {
        let api = DeckAPI(
            serverURL: server.url,
            username: TestServer.alice,
            appPassword: appPassword,
            session: session
        )
        let requests: [(String, () async throws -> Void)] = [
            ("boards", { _ = try await api.getBoards() }),
            ("capabilities", { _ = try await api.deckVersion() }),
            ("user", { _ = try await api.currentUserId() }),
        ]
        for (name, request) in requests {
            do {
                try await request()
                XCTFail("\(name) worked in maintenance mode on \(server.version)")
            } catch {
                XCTAssertEqual(error as? DeckAPIError, .maintenance, "\(name) on \(server.version): \(error)")
            }
        }
    }

    /// Signed in: the app goes read-only and the banner says maintenance mode, not that the server can't be reached.
    func testTheSignedInAppSaysTheServerIsInMaintenance() async throws {
        let store = InMemoryCredentialStore()
        let app = AppState(credentialStore: store, session: session, openURL: { _ in })
        try await app.finishSignIn(credentials)
        await waitUntil(timeout: 10) { !app.isLoading }

        XCTAssertEqual(
            app.connectionProblem,
            .maintenance,
            "on \(server.version): \(app.errorMessage ?? "no message")"
        )
        XCTAssertTrue(app.isReadOnly)
        XCTAssertTrue(app.isLoggedIn, "maintenance mode doesn't end the session")
    }

    /// Signing in: the reply to starting Login Flow v2 says so, and so does `status.php`.
    func testSigningInSaysTheServerIsInMaintenance() async throws {
        let status = await ServerStatus.read(at: server.url, session: session)
        XCTAssertEqual(status?.maintenance, true, "status.php on \(server.version)")

        do {
            _ = try await NextcloudAuth.loginWithBrowser(
                server: ServerAddress.parse(server.url.absoluteString).get(),
                session: session,
                timeout: 5,
                openURL: { _ in XCTFail("The sign-in page was opened in maintenance mode") }
            )
            XCTFail("Signed in to a server in maintenance mode")
        } catch {
            XCTAssertEqual(error as? AuthError, .maintenance, "on \(server.version): \(error)")
            XCTAssertEqual(error.localizedDescription, "The server is in maintenance mode. Try again later.")
        }
    }
}
