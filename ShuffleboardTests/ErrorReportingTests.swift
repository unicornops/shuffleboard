import Foundation
import XCTest
@testable import Shuffleboard

/// What the app says when something fails (#214): the wording for each kind of failure, the banner queue, and where
/// `AppState` sends each failure.
@MainActor
final class ErrorReportingTests: XCTestCase {
    private nonisolated static let boardsJSON = #"[{"id": 1, "title": "One", "archived": false}]"#
    private nonisolated static let stacksJSON = #"""
    [{"id": 10, "title": "To do", "boardId": 1, "order": 0, "cards": [
      {"id": 5, "title": "Card", "stackId": 10, "order": 0, "archived": false}]}]
    """#
    private nonisolated static let archivedJSON = #"""
    [{"id": 10, "title": "To do", "boardId": 1, "order": 0, "cards": [
      {"id": 6, "title": "Old card", "stackId": 10, "order": 0, "archived": true}]}]
    """#

    /// How the stub answers everything but the board list and board 1's lists.
    private let answer = Locked(StubResponse.json("[]"))
    private var store: InMemoryCredentialStore!
    private var announced: [String] = []

    override func setUp() async throws {
        StubURLProtocol.reset()
        store = .signedIn()
        announced = []
        let answer = answer
        answer.withLock { $0 = .json("[]") }
        StubURLProtocol.handler = { request in
            if request.method == "GET", request.path.hasSuffix("/boards") {
                return .json(Self.boardsJSON)
            }
            if request.method == "GET", request.path.hasSuffix("/boards/1/stacks") {
                return .json(Self.stacksJSON)
            }
            return answer.withLock { $0 }
        }
    }

    override func tearDown() async throws {
        StubURLProtocol.reset()
    }

    private func setAnswer(_ response: StubResponse) {
        answer.withLock { $0 = response }
    }

    /// Signed in, with board 1 open and its lists loaded; what it reads out to VoiceOver goes to `announced`.
    private func makeApp() async -> AppState {
        let app = AppState(credentialStore: store, session: StubURLProtocol.session(), openURL: { _ in })
        app.announce = { [weak self] in self?.announced.append($0) }
        await waitUntil { app.window.selectedBoardId == 1 && !app.isLoading }
        await app.loadStacks(boardId: 1)
        return app
    }

    private func card() throws -> Card {
        try JSONDecoder().decode(
            Card.self,
            from: Data(#"{"id": 5, "title": "Card", "stackId": 10, "order": 0, "archived": false}"#.utf8)
        )
    }

    // MARK: - Wording

    /// One of every `DeckAPIError`. The switch has no default, so a new case doesn't compile until it's added here.
    private static var everyAPIError: [DeckAPIError] {
        let statuses = [400, 402, 404, 405, 409, 410, 412, 413, 423, 429, 500, 501, 502, 503, 504, 507, 599]
        let samples: [DeckAPIError] = [
            .invalidURL, .invalidResponse, .notModified, .badRequest("Title is too long"), .unauthorized,
            .permissionDenied, .maintenance, .undecodable("stacks"), .undecodable("stacks", "missing key 'id'"),
        ] + statuses.map(DeckAPIError.httpStatus)
        for sample in samples {
            switch sample {
            case .invalidURL, .invalidResponse, .notModified, .badRequest, .unauthorized, .permissionDenied,
                 .maintenance, .httpStatus, .undecodable:
                continue
            }
        }
        return samples
    }

    private static let otherErrors: [Error] = [
        URLError(.notConnectedToInternet), URLError(.timedOut), URLError(.cannotFindHost),
        URLError(.cannotConnectToHost), URLError(.networkConnectionLost), URLError(.secureConnectionFailed),
        URLError(.serverCertificateUntrusted), URLError(.serverCertificateHasBadDate),
        URLError(.cannotParseResponse), URLError(.badServerResponse),
        DecodingError.dataCorrupted(DecodingError.Context(codingPath: [], debugDescription: "bad")),
    ]

    /// Whether `text` is one of the terse messages the app used to show.
    private static func isTerse(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: #"^HTTP \d+\.?$"#, options: .regularExpression) != nil
            || ["Invalid response", "Invalid URL", "Not modified", "Permission denied", "Unknown error", ""]
            .contains(trimmed)
    }

    func testNoMessageIsOnlyAStatusOrInvalidResponse() {
        for error in Self.everyAPIError {
            let reason = FailureReason.text(for: error)
            XCTAssertFalse(Self.isTerse(reason), "\(error): \(reason)")
            XCTAssertEqual(error.localizedDescription, reason, "DeckAPIError describes itself the same way")
            XCTAssertGreaterThan(reason.split(separator: " ").count, 3, "\(error) isn't a sentence: \(reason)")
            for context in ErrorContext.allCases {
                let message = FailureMessage(context, error: error)
                XCTAssertFalse(Self.isTerse(message.text), "\(context), \(error): \(message.text)")
                XCTAssertTrue(message.text.hasPrefix(context.summary), "\(context) isn't named: \(message.text)")
                XCTAssertTrue(message.text.hasSuffix(reason), "\(error) isn't explained: \(message.text)")
            }
        }
    }

    func testNetworkAndDecodingFailuresAreExplainedToo() {
        for error in Self.otherErrors {
            let reason = FailureReason.text(for: error)
            XCTAssertFalse(Self.isTerse(reason), "\(error): \(reason)")
            XCTAssertGreaterThan(reason.split(separator: " ").count, 3, "\(error) isn't a sentence: \(reason)")
        }
    }

    /// One of every `AuthError` (#215); as with `everyAPIError`, a new case doesn't compile until it's added here.
    private static var everyAuthError: [AuthError] {
        let samples: [AuthError] = [
            .cannotReach(server: "cloud.example"), .needsHTTPS(address: "https://cloud.example"),
            .untrustedCertificate(server: "cloud.example"), .certificateOutOfDate(server: "cloud.example"),
            .secureConnectionFailed(server: "cloud.example"), .notNextcloud(server: "cloud.example"),
            .notInstalled, .maintenance, .loginFlowUnavailable(version: "31.0.4"), .loginFlowUnavailable(version: nil),
            .unexpectedReply, .refused("Access forbidden"), .timedOut,
        ] + [400, 403, 404, 418, 429, 500, 503].flatMap { [AuthError.serverStatus($0), .refusedWithStatus($0)] }
            + otherErrors.compactMap { $0 as? URLError }.map(AuthError.network)
        for sample in samples {
            switch sample {
            case .cannotReach, .needsHTTPS, .untrustedCertificate, .certificateOutOfDate, .secureConnectionFailed,
                 .network, .notNextcloud, .notInstalled, .maintenance, .loginFlowUnavailable, .serverStatus,
                 .unexpectedReply, .refused, .refusedWithStatus, .timedOut:
                continue
            }
        }
        return samples
    }

    func testNoSignInMessageIsOnlyAStatusOrInvalidResponse() {
        let texts = Self.everyAuthError.map(FailureReason.text(for:))
        for (error, text) in zip(Self.everyAuthError, texts) {
            XCTAssertFalse(Self.isTerse(text), "\(error): \(text)")
            XCTAssertEqual(error.localizedDescription, text, "AuthError describes itself the same way")
            XCTAssertGreaterThan(text.split(separator: " ").count, 3, "\(error) isn't a sentence: \(text)")
            XCTAssertTrue(text.hasSuffix(".") || text.hasSuffix("”"), "\(error): \(text)")
        }
        for error in [AuthError.cannotReach(server: "cloud.example"), .untrustedCertificate(server: "cloud.example")] {
            XCTAssertTrue(error.localizedDescription.contains("cloud.example"), "\(error) doesn't name the server")
        }
    }

    func testEveryActionHasItsOwnSentence() {
        let summaries = ErrorContext.allCases.map(\.summary)
        XCTAssertEqual(Set(summaries).count, summaries.count, "two actions share a sentence")
        for (context, summary) in zip(ErrorContext.allCases, summaries) {
            XCTAssertTrue(summary.hasPrefix("Couldn't "), "\(context): \(summary)")
            XCTAssertTrue(summary.hasSuffix("."), "\(context): \(summary)")
            XCTAssertNotEqual(summary, "Something went wrong.", "\(context) has no sentence")
        }
        XCTAssertEqual(ErrorContext.movingCard.summary, "Couldn't move the card.")
        XCTAssertEqual(ErrorContext.uploadingAttachment("a.pdf").summary, "Couldn't upload “a.pdf”.")
    }

    func testStatusesMapToWhatTheyMean() {
        func reason(_ status: Int) -> String {
            FailureReason.text(for: DeckAPIError.httpStatus(status))
        }
        XCTAssertEqual(reason(403), FailureReason.text(for: DeckAPIError.permissionDenied))
        XCTAssertTrue(reason(403).contains("permission"))
        XCTAssertTrue(reason(404).contains("no longer exists"))
        XCTAssertEqual(reason(409), reason(412))
        XCTAssertTrue(reason(409).contains("changed somewhere else"))
        XCTAssertTrue(reason(500).contains("(500)"), "the status stays, for bug reports")
        XCTAssertTrue(reason(500).contains("had a problem"))
        XCTAssertTrue(reason(503).contains("isn't available"))
        XCTAssertTrue(reason(507).contains("storage"))
        XCTAssertNotEqual(reason(507), reason(500))
        XCTAssertTrue(reason(418).contains("(418)"))
        XCTAssertTrue(FailureReason.text(for: URLError(.timedOut)).contains("too long"))
        XCTAssertTrue(FailureReason.text(for: URLError(.notConnectedToInternet)).contains("isn't connected"))
        XCTAssertTrue(FailureReason.text(for: URLError(.serverCertificateUntrusted)).contains("certificate"))
        XCTAssertTrue(FailureReason.text(for: DeckAPIError.undecodable("stacks", "missing key 'id'"))
            .contains("(stacks: missing key 'id')"))
        XCTAssertEqual(
            FailureReason.text(for: DeckAPIError.badRequest("Title is too long")),
            "The server said: “Title is too long”"
        )
    }

    func testMaintenanceModeIsSaidPlainly() {
        let reason = FailureReason.text(for: DeckAPIError.maintenance)
        XCTAssertEqual(reason, "The server is in maintenance mode. Try again later.")
        XCTAssertEqual(reason, FailureReason.text(for: AuthError.maintenance), "the same words as signing in")
        XCTAssertFalse(reason.contains("503"))
        XCTAssertEqual(
            FailureMessage(.movingCard, error: DeckAPIError.maintenance).text,
            "Couldn't move the card. The server is in maintenance mode. Try again later."
        )
        // A 503 that doesn't say why may still be maintenance, or something else.
        XCTAssertTrue(FailureReason.text(for: DeckAPIError.httpStatus(503)).contains("may be down for maintenance"))
    }

    func testCancellationIsRecognised() {
        XCTAssertTrue(FailureReason.isCancellation(CancellationError()))
        XCTAssertTrue(FailureReason.isCancellation(URLError(.cancelled)))
        XCTAssertFalse(FailureReason.isCancellation(URLError(.timedOut)))
    }

    func testAFailureMessageReadsAsTwoSentences() {
        let message = FailureMessage(.movingCard, error: DeckAPIError.httpStatus(500))
        XCTAssertEqual(message.text, "Couldn't move the card. The server had a problem (500). Try again in a moment.")
        XCTAssertEqual(message.localizedDescription, message.text)
        XCTAssertEqual(FailureMessage(.movingCard).text, "Couldn't move the card.")
    }

    func testSkippedFilesAreNamed() {
        XCTAssertTrue(AppState.notAttachedMessage(["a.pdf", "b.png"]).contains("“a.pdf”"))
        XCTAssertTrue(AppState.notAttachedMessage(["a.pdf", "b.png"]).contains("“b.png”"))
    }

    // MARK: - The banner queue

    func testTheQueueShowsTheNewestFewAndCountsTheRest() {
        var queue = BannerQueue()
        XCTAssertTrue(queue.isEmpty)
        XCTAssertNil(queue.newest)
        for number in 1 ... 5 {
            queue.add(.failure, title: "Failure \(number)")
        }
        XCTAssertEqual(queue.visible.map(\.title), ["Failure 3", "Failure 4", "Failure 5"])
        XCTAssertEqual(queue.hiddenCount, 2)
        XCTAssertEqual(queue.newest?.title, "Failure 5")

        // Dismissing one brings an older one back into view.
        queue.dismiss(queue.visible[1].id)
        XCTAssertEqual(queue.visible.map(\.title), ["Failure 2", "Failure 3", "Failure 5"])
        XCTAssertEqual(queue.hiddenCount, 1)

        queue.dismissAll()
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(queue.hiddenCount, 0)
    }

    func testTheSameMessageIsNotQueuedTwice() {
        var queue = BannerQueue()
        let first = queue.add(.failure, title: "Couldn't move the card.", detail: "Why")
        queue.add(.failure, title: "Couldn't delete the card.", detail: "Why")
        let again = queue.add(.failure, title: "Couldn't move the card.", detail: "Why")

        XCTAssertEqual(queue.banners.map(\.title), ["Couldn't delete the card.", "Couldn't move the card."])
        XCTAssertNotEqual(first.id, again.id, "it counts as new, and moves to the front")
        // A different reason, or a different kind, is a different message.
        queue.add(.failure, title: "Couldn't move the card.", detail: "Another reason")
        queue.add(.information, title: "Couldn't move the card.", detail: "Why")
        XCTAssertEqual(queue.banners.count, 4)
    }

    func testTheQueueDropsTheOldestBeyondItsCapacity() {
        var queue = BannerQueue()
        for number in 1 ... BannerQueue.capacity + 5 {
            queue.add(.failure, title: "Failure \(number)")
        }
        XCTAssertEqual(queue.banners.count, BannerQueue.capacity)
        XCTAssertEqual(queue.banners.first?.title, "Failure 6")
        XCTAssertEqual(Set(queue.banners.map(\.id)).count, BannerQueue.capacity, "ids are never reused")
    }

    func testABannersTextIsItsTitleAndDetail() {
        var queue = BannerQueue()
        XCTAssertEqual(queue.add(.failure, title: "What.", detail: "Why.").text, "What. Why.")
        XCTAssertEqual(queue.add(.failure, title: "What.").text, "What.")
    }

    // MARK: - The room banners take (#250)

    func testBannersTakeAtMostTwoFifthsOfASheet() {
        // The card sheet, and the Labels sheet, the shortest.
        XCTAssertEqual(BannerArea.maximumHeight(within: 660), 264, accuracy: 0.001)
        XCTAssertEqual(BannerArea.maximumHeight(within: 440), 176, accuracy: 0.001)
    }

    func testAShortWindowStillHasRoomForABannerButNoMoreThanItsHeight() {
        XCTAssertEqual(BannerArea.maximumHeight(within: 150), BannerArea.minimumHeight)
        XCTAssertEqual(BannerArea.maximumHeight(within: 60), 60)
    }

    func testAnUnknownHeightGetsTheDefault() {
        XCTAssertEqual(BannerArea.maximumHeight(within: nil), BannerArea.defaultHeight)
        XCTAssertEqual(BannerArea.maximumHeight(within: .infinity), BannerArea.defaultHeight)
        XCTAssertEqual(BannerArea.maximumHeight(within: 0), BannerArea.defaultHeight)
    }

    // MARK: - Where AppState sends failures

    func testAFailedActionShowsABannerNamingItAndReadsItOut() async throws {
        let app = await makeApp()
        setAnswer(.status(500))

        try await app.archiveCard(card(), boardId: 1)

        let banner = try XCTUnwrap(app.banners.newest)
        XCTAssertEqual(banner.kind, .failure)
        XCTAssertEqual(banner.title, "Couldn't archive the card.")
        XCTAssertEqual(banner.detail, "The server had a problem (500). Try again in a moment.")
        XCTAssertEqual(announced, [banner.text], "VoiceOver hears it once")
        XCTAssertNil(app.errorMessage, "the sidebar and login screen have nothing to do with it")
        XCTAssertNil(app.connectionProblem)
    }

    func testFailuresQueueUpRatherThanReplacingEachOther() async throws {
        let app = await makeApp()
        setAnswer(.status(403))

        try await app.archiveCard(card(), boardId: 1)
        await app.deleteStack(boardId: 1, stackId: 10)
        await app.deleteStack(boardId: 1, stackId: 10)

        XCTAssertEqual(app.banners.banners.map(\.title), ["Couldn't archive the card.", "Couldn't delete the list."])
        try app.dismissBanner(XCTUnwrap(app.banners.newest?.id))
        XCTAssertEqual(app.banners.banners.map(\.title), ["Couldn't archive the card."])
    }

    func testTryAgainRepeatsAnIdempotentAction() async throws {
        let app = await makeApp()
        setAnswer(.status(500))
        try await app.archiveCard(card(), boardId: 1)
        let banner = try XCTUnwrap(app.banners.newest)
        XCTAssertNotNil(banner.retry, "archiving twice is harmless")

        // Still failing: the banner comes back.
        await app.retry(banner)
        XCTAssertEqual(app.banners.banners.map(\.title), ["Couldn't archive the card."])
        XCTAssertNotEqual(app.banners.newest?.id, banner.id)

        setAnswer(.json("{}"))
        let before = StubURLProtocol.requests.count
        try await app.retry(XCTUnwrap(app.banners.newest))
        XCTAssertTrue(app.banners.isEmpty)
        XCTAssertTrue(StubURLProtocol.requests.dropFirst(before).contains { $0.path.hasSuffix("/cards/5/archive") })
    }

    func testActionsThatCantSafelyBeRepeatedOfferNoTryAgain() async throws {
        let app = await makeApp()
        setAnswer(.status(500))

        _ = await app.createCard(boardId: 1, stackId: 10, title: "New")
        XCTAssertNil(app.banners.newest?.retry, "a second card might be created")
        _ = try await app.addComment("Hello", to: card())
        XCTAssertNil(app.banners.newest?.retry)
        await app.deleteCard(boardId: 1, stackId: 10, cardId: 5)
        XCTAssertNil(app.banners.newest?.retry)
    }

    func testAFailedRefreshOffersTryAgain() async throws {
        let app = await makeApp()
        let failing = Locked(true)
        StubURLProtocol.handler = { request in
            if request.path.hasSuffix("/boards") {
                return failing.withLock { $0 } ? .status(500) : .json(Self.boardsJSON)
            }
            return .json(Self.stacksJSON)
        }

        await app.refresh()

        let banner = try XCTUnwrap(app.banners.newest)
        XCTAssertEqual(banner.title, "Couldn't refresh your boards.")
        XCTAssertNil(app.errorMessage, "the boards are still listed, so the sidebar has nothing to explain")
        XCTAssertEqual(app.boards.map(\.id), [1])

        failing.withLock { $0 = false }
        await app.retry(banner)
        XCTAssertTrue(app.banners.isEmpty)
    }

    func testCancelledRequestsShowNothing() async {
        let app = await makeApp()

        app.report(CancellationError(), while: .loadingComments)
        app.report(URLError(.cancelled), while: .searchingSharees)

        XCTAssertTrue(app.banners.isEmpty)
        XCTAssertTrue(announced.isEmpty)
    }

    func testAnEndedSessionSignsOutRatherThanShowingAFailure() async throws {
        let app = await makeApp()
        setAnswer(.status(401))

        try await app.archiveCard(card(), boardId: 1)

        XCTAssertFalse(app.isLoggedIn)
        XCTAssertTrue(app.banners.isEmpty)
        XCTAssertEqual(app.errorMessage, DeckAPIError.unauthorized.localizedDescription, "on the login screen")
    }

    // MARK: - Sheets show their own errors

    func testCreateSheetsGetTheirErrorAndNothingElseDoes() async {
        let app = await makeApp()
        setAnswer(.status(507))

        let list = await failure { try await app.createStack(boardId: 1, title: "New") }
        let board = await failure { try await app.createBoard(title: "New", color: "31CC7C") }
        let label = await failure { _ = try await app.createLabel(boardId: 1, title: "New", color: "31CC7C") }

        let reason = FailureReason.text(forStatus: 507)
        XCTAssertEqual(list, FailureMessage(summary: "Couldn't create the list.", reason: reason))
        XCTAssertEqual(board, FailureMessage(summary: "Couldn't create the board.", reason: reason))
        XCTAssertEqual(label, FailureMessage(summary: "Couldn't create the label.", reason: reason))
        XCTAssertNil(app.errorMessage, "a sheet can no longer show another action's error, or leave one behind")
        XCTAssertTrue(app.banners.isEmpty, "said once, in the sheet")
    }

    func testAFailedBoardLoadDoesNotReachTheSheets() async {
        // No boards at all: the sidebar explains, as before.
        StubURLProtocol.handler = { _ in .status(500) }
        let app = AppState(credentialStore: store, session: StubURLProtocol.session(), openURL: { _ in })
        await waitUntil { !app.isLoading && app.errorMessage != nil }

        XCTAssertEqual(app.errorMessage, FailureReason.text(forStatus: 500), "why the sidebar is empty")
        XCTAssertTrue(app.banners.isEmpty)
    }

    func testAFailedCardSaveIsForTheSheet() async throws {
        let app = await makeApp()
        setAnswer(.status(404))
        var draft = try CardDraft(card: card())
        draft.fields.title = "Renamed"

        let refused = await failure { _ = try await app.saveCard(draft, cardId: 5, boardId: 1, stackId: 10) }

        XCTAssertEqual(refused?.summary, "Couldn't save the card.")
        XCTAssertEqual(refused?.reason, FailureReason.text(forStatus: 404))
        XCTAssertTrue(app.banners.isEmpty)
        XCTAssertNil(app.errorMessage)
    }

    // MARK: - Archived cards

    func testTheArchivedCardsSheetShowsAnErrorAndCanTryAgain() async {
        let app = await makeApp()
        let model = ArchivedCardsModel()
        guard case .loading = model.state else { return XCTFail("starts loading") }
        setAnswer(.status(500))

        await model.load(boardId: 1, from: app)

        guard case let .failed(reason) = model.state else {
            return XCTFail("still \(model.state): the sheet would show its spinner for ever")
        }
        XCTAssertEqual(reason, "The server had a problem (500). Try again in a moment.")
        XCTAssertTrue(model.stacksWithArchivedCards.isEmpty)
        XCTAssertTrue(app.banners.isEmpty, "said in the sheet, in place of the cards")

        // Try Again, with the server answering.
        setAnswer(.json(Self.archivedJSON))
        await model.load(boardId: 1, from: app)

        guard case .loaded = model.state else { return XCTFail("still \(model.state)") }
        XCTAssertEqual(model.stacksWithArchivedCards.flatMap(\.archivedCards).map(\.title), ["Old card"])
    }

    func testUnarchivingTakesTheCardOffTheSheetUnlessItFails() async throws {
        let app = await makeApp()
        let model = ArchivedCardsModel()
        setAnswer(.json(Self.archivedJSON))
        await model.load(boardId: 1, from: app)
        let card = try XCTUnwrap(model.stacksWithArchivedCards.first?.archivedCards.first)

        setAnswer(.status(403))
        await model.unarchive(card, boardId: 1, in: app.window)
        XCTAssertEqual(model.stacksWithArchivedCards.flatMap(\.archivedCards).map(\.id), [6], "still there")
        XCTAssertEqual(app.banners.newest?.title, "Couldn't unarchive the card.")
        XCTAssertTrue(model.unarchiving.isEmpty)

        setAnswer(.json("{}"))
        await model.unarchive(card, boardId: 1, in: app.window)
        XCTAssertTrue(model.stacksWithArchivedCards.isEmpty)
    }

    // MARK: - Offline (#156)

    func testLosingTheServerDuringAnActionLeavesAPassingNoteNotAFailure() async throws {
        let app = await makeApp()
        app.informationBannerLifetime = 0.05
        setAnswer(StubResponse(error: URLError(.cannotConnectToHost)))

        try await app.archiveCard(card(), boardId: 1)

        XCTAssertEqual(app.connectionProblem, .serverUnreachable, "the offline banner explains")
        let note = try XCTUnwrap(app.banners.newest)
        XCTAssertEqual(note.kind, .information)
        XCTAssertEqual(note.title, "Couldn't archive the card.")
        XCTAssertNil(note.retry, "nothing can be changed until the server is back")
        XCTAssertEqual(app.banners.banners.count, 1)

        await waitUntil { app.banners.isEmpty }
        XCTAssertTrue(app.banners.isEmpty, "it goes away by itself")
        XCTAssertEqual(app.connectionProblem, .serverUnreachable)
    }

    func testLoadsThatCantReachTheServerShowNoBannerAtAll() async throws {
        let app = await makeApp()
        setAnswer(StubResponse(error: URLError(.notConnectedToInternet)))

        let comments = try await app.comments(for: card(), offset: 0)
        _ = await app.getAttachments(boardId: 1, stackId: 10, cardId: 5)
        _ = await app.searchSharees("al")

        XCTAssertNil(comments)
        XCTAssertEqual(app.connectionProblem, .offline)
        XCTAssertTrue(app.banners.isEmpty, "the offline banner says why nothing loads")
        XCTAssertTrue(announced.isEmpty)
    }

    func testAGatewayErrorCountsAsUnreachableNotAsAFailureBanner() async {
        let app = await makeApp()
        setAnswer(.status(503))

        await app.deleteStack(boardId: 1, stackId: 10)

        XCTAssertEqual(app.connectionProblem, .serverUnreachable)
        XCTAssertEqual(app.banners.banners.map(\.kind), [.information])
    }

    func testMaintenanceModeDuringAnActionSaysSo() async throws {
        let app = await makeApp()
        app.informationBannerLifetime = 60
        StubURLProtocol.handler = StubResponse.maintenance

        try await app.archiveCard(card(), boardId: 1)

        XCTAssertEqual(app.connectionProblem, .maintenance)
        let note = try XCTUnwrap(app.banners.newest)
        XCTAssertEqual(note.kind, .information)
        XCTAssertEqual(note.title, "Couldn't archive the card.")
        XCTAssertEqual(note.detail, "The server is in maintenance mode. Try again later.")
        XCTAssertEqual(app.banners.banners.count, 1)
    }

    func testMaintenanceModeInASheetSaysSo() async {
        let app = await makeApp()
        StubURLProtocol.handler = StubResponse.maintenance

        let refused = await failure { try await app.createStack(boardId: 1, title: "New") }

        XCTAssertEqual(refused?.reason, "The server is in maintenance mode. Try again later.")
        XCTAssertEqual(app.connectionProblem, .maintenance)
        XCTAssertTrue(app.banners.isEmpty)
    }

    func testFailuresStayUntilDismissed() async throws {
        let app = await makeApp()
        app.informationBannerLifetime = 0.05
        setAnswer(.status(500))

        try await app.archiveCard(card(), boardId: 1)
        await sleep(seconds: 0.2)

        XCTAssertEqual(app.banners.banners.map(\.kind), [.failure])
    }

    func testASheetsFailureAlsoTurnsTheAppReadOnlyWhenTheServerIsGone() async {
        let app = await makeApp()
        setAnswer(StubResponse(error: URLError(.timedOut)))

        let refused = await failure { try await app.createStack(boardId: 1, title: "New") }

        XCTAssertEqual(refused?.reason, FailureReason.text(for: URLError(.timedOut)))
        XCTAssertEqual(app.connectionProblem, .serverUnreachable)
        XCTAssertTrue(app.banners.isEmpty)
    }

    // MARK: - Files that weren't attached

    func testSkippedFilesAreReportedByName() async {
        let app = await makeApp()

        app.reportUnreadableFiles([])
        app.reportSkippedFolders([])
        XCTAssertTrue(app.banners.isEmpty)

        app.reportUnreadableFiles(["secret.pdf"])
        XCTAssertEqual(app.banners.newest?.kind, .failure)
        XCTAssertEqual(app.banners.newest?.title.contains("“secret.pdf”"), true)
        app.reportSkippedFolders(["Photos"])
        XCTAssertEqual(app.banners.newest?.title.contains("“Photos”"), true)
        XCTAssertEqual(app.banners.banners.count, 2)
        XCTAssertEqual(announced.count, 2)
    }

    func testAFailedUploadNamesTheFile() async throws {
        let app = await makeApp()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        setAnswer(.status(413))

        let uploaded = await app.uploadAttachment(boardId: 1, stackId: 10, cardId: 5, fileURL: file)

        XCTAssertFalse(uploaded)
        XCTAssertEqual(app.banners.newest?.title, "Couldn't upload “\(file.lastPathComponent)”.")
        XCTAssertEqual(app.banners.newest?.detail, FailureReason.text(forStatus: 413))
    }

    func testAFileThatCantBeReadIsReportedNotSkipped() async throws {
        let app = await makeApp()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString).txt")

        let uploaded = await app.uploadAttachment(boardId: 1, stackId: 10, cardId: 5, fileURL: missing)

        XCTAssertFalse(uploaded)
        XCTAssertEqual(app.banners.newest?.title, "Couldn't upload “\(missing.lastPathComponent)”.")
        XCTAssertFalse(try XCTUnwrap(app.banners.newest?.detail).isEmpty)
    }

    // MARK: - Signing out

    func testSigningOutSaysWhenTheKeychainCouldNotBeUpdated() async {
        let app = await makeApp()
        store.saveError = CocoaError(.fileWriteNoPermission)

        app.logout()

        XCTAssertFalse(app.isLoggedIn, "signed out of the app all the same")
        XCTAssertEqual(app.errorMessage?.contains("Keychain"), true, "the login screen says it may come back")
        XCTAssertEqual(app.errorMessage?.contains("rob@cloud.example"), true)
    }

    func testSigningOutOfOneOfTwoAccountsSaysSoInABanner() async {
        store = .signedIn("rob", "alice")
        let app = AppState(credentialStore: store, session: StubURLProtocol.session(), openURL: { _ in })
        app.announce = { _ in }
        await waitUntil { !app.isLoading }
        store.saveError = CocoaError(.fileWriteNoPermission)

        app.logout()

        XCTAssertTrue(app.isLoggedIn)
        XCTAssertEqual(app.activeAccount?.username, "alice")
        XCTAssertEqual(app.banners.newest?.kind, .failure)
        XCTAssertEqual(app.banners.newest?.title.contains("Keychain"), true)
        XCTAssertNil(app.errorMessage)
        await waitUntil { !app.isLoading }
    }

    func testAKeychainThatWorksSaysNothing() async {
        let app = await makeApp()

        app.logout()

        XCTAssertNil(app.errorMessage)
        XCTAssertTrue(app.banners.isEmpty)
    }
}
