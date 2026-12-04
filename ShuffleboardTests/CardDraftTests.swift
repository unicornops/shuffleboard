import Foundation
import XCTest
@testable import Shuffleboard

/// The card sheet never loses or silently overwrites work (#211): what it counts as a change, saving only those
/// changes onto the card as the server has it now, conflicts, checklist ticks, and asking before something else
/// replaces the sheet.
@MainActor
final class CardDraftTests: XCTestCase {
    private var store: InMemoryCredentialStore!
    /// The one card on the stub server, as Deck would answer for it, changed by the PUTs it gets.
    private var server: StubCardServer!

    override func setUp() async throws {
        StubURLProtocol.reset()
        store = .signedIn()
        server = StubCardServer()
    }

    override func tearDown() async throws {
        StubURLProtocol.reset()
    }

    private static let due = DeckDate.parse("2026-12-24T09:00:00+00:00")!

    /// An `AppState` signed in against the stub server, with board 1 open.
    private func makeApp() async -> AppState {
        StubURLProtocol.handler = server.handler
        let app = AppState(credentialStore: store, session: StubURLProtocol.session(), openURL: { _ in })
        await waitUntil { app.window.selectedBoardId == 1 && !app.isLoading }
        await app.loadStacks(boardId: 1)
        return app
    }

    /// The card as the board shows it now.
    private func boardCard(_ app: AppState) throws -> Card {
        try XCTUnwrap(app.window.stacks.first?.cards?.first)
    }

    private var puts: [RecordedRequest] {
        StubURLProtocol.requests.filter { $0.method == "PUT" }
    }

    // MARK: - The draft

    func testOnlyFieldsTheUserChangedAreChanges() throws {
        var draft = try CardDraft(card: server.card())
        XCTAssertFalse(draft.hasChanges)

        draft.fields.dueDate = Self.due
        draft.fields.title = "Typed"
        draft.fields.title = server.title
        XCTAssertEqual(draft.changedFields, [.dueDate], "a title typed and put back isn't a change")

        draft.fields.dueDate = nil
        XCTAssertFalse(draft.hasChanges)
    }

    func testCatchingUpShowsTheServersValuesInFieldsTheUserHasntChanged() throws {
        var draft = try CardDraft(card: server.card())
        draft.fields.title = "Mine"
        draft.fields.dueDate = Self.due

        var theirs = draft.base
        theirs.title = "Theirs"
        theirs.description = "Their notes"
        theirs.dueDate = Self.due
        draft.catchUp(with: theirs)

        XCTAssertEqual(draft.fields.title, "Mine", "the user's change is kept")
        XCTAssertEqual(draft.fields.description, "Their notes", "a field the user didn't touch follows the server")
        XCTAssertEqual(draft.changedFields, [.title], "the server now has the user's due date too")
    }

    func testMarkingDoneStampsNowUnlessTheServerHasItDoneAlready() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var draft = try CardDraft(card: server.card())
        draft.fields.isDone = true

        var card = try server.card()
        XCTAssertEqual(draft.merged(onto: card, now: now).done, DeckDate.string(from: now))
        card.done = "2026-01-01T00:00:00+00:00"
        XCTAssertEqual(draft.merged(onto: card, now: now).done, "2026-01-01T00:00:00+00:00")
    }

    // MARK: - Saving onto the server's copy

    /// The issue's first case: a colleague changes the description while the sheet is open; saving a due date
    /// leaves their description alone.
    func testSavingADueDateKeepsADescriptionChangedOnTheServer() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["description"] = "Written in the browser" }

        editor.hasDueDate = true
        editor.dueDate = Self.due
        let saved = await editor.save(with: app)

        XCTAssertTrue(saved)
        XCTAssertNil(editor.saveError)
        XCTAssertEqual(puts.count, 1)
        XCTAssertEqual(puts.first?.json?["description"] as? String, "Written in the browser")
        XCTAssertEqual(DeckDate.parse(puts.first?.json?["duedate"] as? String), Self.due)
        XCTAssertEqual(server.value("description") as? String, "Written in the browser")
        XCTAssertEqual(try boardCard(app).description, "Written in the browser", "the board was reloaded")
        XCTAssertFalse(editor.hasUnsavedChanges)
    }

    func testAFieldChangedHereAndOnTheServerIsAConflictNotAnOverwrite() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["description"] = "Theirs" }
        editor.draft.fields.description = "Mine"
        editor.draft.fields.title = "Renamed"

        let saved = await editor.save(with: app, then: .archive)

        XCTAssertFalse(saved)
        XCTAssertTrue(puts.isEmpty, "nothing is sent until the user chooses")
        let conflict = try XCTUnwrap(editor.conflict)
        XCTAssertEqual(conflict.fields, [.description], "the title wasn't changed on the server")
        XCTAssertEqual(conflict.serverFields.description, "Theirs")
        XCTAssertEqual(editor.exitAfterSave, .archive, "where Save goes on to once the conflict is settled")
        XCTAssertNil(editor.saveError)

        editor.settleConflict(keepingMine: true)
        XCTAssertNil(editor.conflict)
        let savedAgain = await editor.save(with: app)
        XCTAssertTrue(savedAgain)
        XCTAssertEqual(server.value("description") as? String, "Mine")
        XCTAssertEqual(server.value("title") as? String, "Renamed")
    }

    func testTakingTheirsKeepsTheServersValueAndSavesTheRest() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["description"] = "Theirs" }
        editor.draft.fields.description = "Mine"
        editor.draft.fields.title = "Renamed"
        let saved = await editor.save(with: app)
        XCTAssertFalse(saved)

        editor.settleConflict(keepingMine: false)
        XCTAssertEqual(editor.draft.fields.description, "Theirs")
        let savedAgain = await editor.save(with: app)

        XCTAssertTrue(savedAgain)
        XCTAssertEqual(server.value("description") as? String, "Theirs")
        XCTAssertEqual(server.value("title") as? String, "Renamed")
    }

    func testTheSameChangeOnBothSidesIsNoConflict() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["title"] = "Agreed" }
        editor.draft.fields.title = "Agreed"

        let saved = await editor.save(with: app)

        XCTAssertTrue(saved)
        XCTAssertNil(editor.conflict)
    }

    func testSavingWithNothingChangedSendsNothing() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)

        let saved = await editor.save(with: app)

        XCTAssertTrue(saved)
        XCTAssertTrue(puts.isEmpty)
    }

    /// The update goes to the list the card is in now: Deck moves a card to the list in the URL, so the sheet's
    /// list would move it back if someone moved it meanwhile.
    func testSavingUsesTheListTheCardIsInNow() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["stackId"] = 20 }
        editor.draft.fields.title = "Renamed"

        let saved = await editor.save(with: app)

        XCTAssertTrue(saved)
        XCTAssertEqual(puts.first?.path, "/index.php/apps/deck/api/v1.0/boards/1/stacks/20/cards/5")
    }

    func testAFailedSaveKeepsTheDraftAndSaysWhy() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        editor.draft.fields.title = "Renamed"
        StubURLProtocol.handler = { _ in .status(403) }

        let saved = await editor.save(with: app)

        XCTAssertFalse(saved)
        XCTAssertEqual(editor.saveError, FailureMessage(.savingCard, error: DeckAPIError.permissionDenied).text)
        XCTAssertEqual(editor.draft.fields.title, "Renamed")
        XCTAssertTrue(editor.hasUnsavedChanges)
    }

    // MARK: - Mark as Done from the board

    func testMarkingDoneDoesNotRevertATitleChangedOnTheServer() async throws {
        let app = await makeApp()
        let card = try boardCard(app)
        server.change { $0["title"] = "Renamed in the browser" }

        await app.setCardDone(boardId: 1, card: card, done: true)

        XCTAssertNil(app.actionError)
        XCTAssertEqual(puts.count, 1)
        XCTAssertEqual(puts.first?.json?["title"] as? String, "Renamed in the browser")
        XCTAssertNotNil(DeckDate.parse(server.value("done") as? String))
        XCTAssertEqual(server.value("title") as? String, "Renamed in the browser")
    }

    func testMarkingDoneACardAlreadyDoneOnTheServerSendsNothing() async throws {
        let app = await makeApp()
        let card = try boardCard(app)
        server.change { $0["done"] = "2026-01-01T00:00:00+00:00" }

        await app.setCardDone(boardId: 1, card: card, done: true)

        XCTAssertTrue(puts.isEmpty)
        XCTAssertNil(app.actionError)
    }

    // MARK: - Checklists

    func testATickIsSavedStraightAwayKeepingOtherChangesToTheDescription() async throws {
        server.change { $0["description"] = "- [ ] Milk\n- [ ] Eggs" }
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["description"] = "- [ ] Milk\n- [ ] Eggs\n- [ ] Bread" }

        editor.toggleTask(atLine: 1, with: app)
        XCTAssertEqual(editor.draft.fields.description, "- [ ] Milk\n- [x] Eggs", "shown straight away")
        XCTAssertFalse(editor.hasUnsavedChanges, "a tick isn't a change waiting for Save")
        await waitUntil { self.server.value("description") as? String != "- [ ] Milk\n- [ ] Eggs\n- [ ] Bread" }

        XCTAssertEqual(server.value("description") as? String, "- [ ] Milk\n- [x] Eggs\n- [ ] Bread")
        await waitUntil { editor.draft.fields.description.hasSuffix("Bread") }
        XCTAssertFalse(editor.hasUnsavedChanges)
        XCTAssertNil(app.actionError)
    }

    func testATickOnAnItemChangedElsewhereIsntSaved() async throws {
        server.change { $0["description"] = "- [ ] Milk\n- [ ] Eggs" }
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        server.change { $0["description"] = "- [ ] Milk\n- [ ] Butter" }

        editor.toggleTask(atLine: 1, with: app)
        await waitUntil { app.actionError != nil }

        XCTAssertTrue(puts.isEmpty)
        XCTAssertEqual(app.banners.newest?.title, "Couldn't save the checklist item.")
        XCTAssertEqual(editor.draft.fields.description, "- [ ] Milk\n- [ ] Butter", "the server's version is shown")
        XCTAssertFalse(editor.hasUnsavedChanges)
    }

    func testATickInADescriptionBeingEditedWaitsForSave() async throws {
        server.change { $0["description"] = "- [ ] Milk" }
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        editor.draft.fields.description = "- [ ] Milk\n- [ ] Tea"

        editor.toggleTask(atLine: 0, with: app)
        await sleep(seconds: 0.2)

        XCTAssertTrue(puts.isEmpty)
        XCTAssertEqual(editor.draft.fields.description, "- [x] Milk\n- [ ] Tea")
        XCTAssertTrue(editor.hasUnsavedChanges)
    }

    func testATickThatCouldntBeSavedBecomesAnUnsavedChange() async throws {
        server.change { $0["description"] = "- [ ] Milk" }
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        StubURLProtocol.handler = { _ in .status(500) }

        editor.toggleTask(atLine: 0, with: app)
        await waitUntil { app.actionError != nil }
        await waitUntil { editor.hasUnsavedChanges }

        XCTAssertEqual(editor.draft.fields.description, "- [x] Milk", "the tick is kept")
        XCTAssertEqual(editor.draft.changedFields, [.description])
    }

    // MARK: - Keeping up with the server

    func testARefreshUpdatesUntouchedFieldsInTheOpenSheet() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        editor.draft.fields.title = "Mine"
        server.change {
            $0["title"] = "Theirs"
            $0["description"] = "Their notes"
            $0["lastModified"] = 200
        }

        await app.loadStacks(boardId: 1)
        try editor.catchUp(with: boardCard(app))

        XCTAssertEqual(editor.draft.fields.title, "Mine")
        XCTAssertEqual(editor.draft.fields.description, "Their notes")

        var older = try boardCard(app)
        older.description = "Stale"
        older.lastModified = 150
        editor.catchUp(with: older)
        XCTAssertEqual(editor.draft.fields.description, "Their notes", "an older copy is ignored")
    }

    // MARK: - Comments

    func testACommentBeingWrittenCountsAsUnsavedAndSaveSendsIt() async throws {
        let app = await makeApp()
        let editor = try CardEditor(card: boardCard(app), boardId: 1)
        editor.commentDraft = "   "
        XCTAssertFalse(editor.hasUnsavedChanges, "a blank comment is nothing to lose")
        editor.commentDraft = " Looks good "
        XCTAssertTrue(editor.hasUnsavedChanges)

        let saved = await editor.save(with: app)

        XCTAssertTrue(saved)
        let posted = try XCTUnwrap(StubURLProtocol.requests
            .first { $0.method == "POST" && $0.path.hasSuffix("/comments") })
        XCTAssertEqual(posted.json?["message"] as? String, "Looks good")
        XCTAssertEqual(editor.commentDraft, "")
        XCTAssertFalse(editor.hasUnsavedChanges)
    }

    // MARK: - Archiving

    func testAFailedArchiveSaysSo() async throws {
        let app = await makeApp()
        let card = try boardCard(app)
        StubURLProtocol.handler = { _ in .status(403) }

        let archived = await app.archiveCard(card, boardId: 1)

        XCTAssertFalse(archived, "the sheet stays open")
        XCTAssertEqual(app.banners.newest?.title, "Couldn't archive the card.")
    }

    // MARK: - Opening something else over the sheet

    func testOpeningAnotherCardWaitsWhileTheSheetHasUnsavedChanges() async throws {
        let app = await makeApp()
        let account = try XCTUnwrap(app.activeAccount)
        let card = try boardCard(app)
        app.window.openedCard = card
        let editor = CardEditor(card: card, boardId: 1)
        app.window.cardEditor = editor

        editor.draft.fields.title = "Unsaved"
        await app.window.openCard(id: 6, boardId: 1, accountId: account.id)
        XCTAssertEqual(app.window.openedCard?.id, 5, "the sheet stays until the user answers")
        XCTAssertNotNil(app.window.cardWaitingToOpen)

        app.window.cancelWaitingOpen()
        XCTAssertNil(app.window.cardWaitingToOpen)
        XCTAssertEqual(app.window.openedCard?.id, 5)

        await app.window.openCard(id: 6, boardId: 1, accountId: account.id)
        await app.window.continueWaitingOpen()
        XCTAssertEqual(app.window.openedCard?.id, 6, "opened once the changes were saved or discarded")
        XCTAssertNil(app.window.cardWaitingToOpen)
    }

    func testOpeningAnotherCardOverACleanSheetDoesntAsk() async throws {
        let app = await makeApp()
        let account = try XCTUnwrap(app.activeAccount)
        let card = try boardCard(app)
        app.window.openedCard = card
        let editor = CardEditor(card: card, boardId: 1)
        app.window.cardEditor = editor

        await app.window.openCard(id: 6, boardId: 1, accountId: account.id)

        XCTAssertEqual(app.window.openedCard?.id, 6)
        XCTAssertNil(app.window.cardWaitingToOpen)
    }

    func testSwitchingBoardsClosesTheCardsSheet() async throws {
        let app = await makeApp()
        app.window.openedCard = try boardCard(app)

        app.window.selectedBoardId = 2

        XCTAssertNil(app.window.openedCard, "a card's sheet belongs to its board")
    }

    // MARK: - Closing the window or quitting (#249)

    /// A window on board 1 showing card 5's sheet; `edited` gives it an unsaved change.
    private func windowWithCard(_ app: AppState, edited: Bool) throws -> (BoardWindow, CardEditor) {
        let window = BoardWindow(app: app, boardId: 1)
        let card = try boardCard(app)
        window.openedCard = card
        let editor = CardEditor(card: card, boardId: 1)
        editor.window = window
        window.cardEditor = editor
        if edited {
            editor.draft.fields.description = "Not saved yet"
        }
        return (window, editor)
    }

    private func ids(_ windows: [BoardWindow]) -> [ObjectIdentifier] {
        windows.map(ObjectIdentifier.init)
    }

    /// Starts quitting with `windows`, recording the reply.
    private func quit(_ app: AppState, _ windows: [BoardWindow], replies: Locked<[Bool]>) -> QuitReview.Decision {
        QuitReview.start(in: app, windows: windows) { quitting in
            replies.withLock { $0.append(quitting) }
        }
    }

    func testOnlyWindowsWithUnsavedChangesBlockClosingOrQuitting() async throws {
        let app = await makeApp()
        let (clean, cleanEditor) = try windowWithCard(app, edited: false)
        let empty = BoardWindow(app: app, boardId: 1)
        XCTAssertTrue(QuitReview.windowsBlocking(in: [clean, empty]).isEmpty)

        // The windows hold their sheets' editors weakly; the sheets hold them.
        let (edited, editedEditor) = try windowWithCard(app, edited: true)
        let (commenting, commentEditor) = try windowWithCard(app, edited: false)
        commentEditor.commentDraft = "A comment not posted yet"
        XCTAssertEqual(
            ids(QuitReview.windowsBlocking(in: [clean, edited, empty, commenting])),
            ids([edited, commenting]),
            "the windows with changes, in the order given"
        )
        withExtendedLifetime([cleanEditor, editedEditor]) {}
    }

    func testQuittingWithNoUnsavedChangesGoesAheadAtOnce() async throws {
        let app = await makeApp()
        let (window, editor) = try windowWithCard(app, edited: false)
        let replies = Locked<[Bool]>([])

        XCTAssertEqual(quit(app, [window, BoardWindow(app: app)], replies: replies), .quitNow)
        XCTAssertEqual(quit(app, [], replies: replies), .quitNow, "the sign-in screen, or no windows")
        XCTAssertNil(editor.exitAwaitingAnswer)
        XCTAssertNil(app.quitReview)
        XCTAssertEqual(replies.withLock { $0 }, [], "AppKit is answered straight away instead")
    }

    func testQuittingAsksEachWindowWithUnsavedChangesInTurn() async throws {
        let app = await makeApp()
        let (first, firstEditor) = try windowWithCard(app, edited: true)
        let (clean, cleanEditor) = try windowWithCard(app, edited: false)
        let (second, secondEditor) = try windowWithCard(app, edited: true)
        let firstHost = FakeWindowHost()
        let secondHost = FakeWindowHost()
        first.host = firstHost
        second.host = secondHost
        let replies = Locked<[Bool]>([])

        XCTAssertEqual(quit(app, [first, clean, second], replies: replies), .wait)
        XCTAssertEqual(firstEditor.exitAwaitingAnswer, .quit, "the window in front asks first")
        XCTAssertEqual(firstHost.broughtForward, 1, "and comes forward")
        XCTAssertEqual(secondHost.broughtForward, 0)
        XCTAssertNil(secondEditor.exitAwaitingAnswer, "one dialog at a time")
        XCTAssertTrue(app.quitReview?.asking === first)

        app.quitReview?.answered(by: second, quitting: true)
        XCTAssertTrue(app.quitReview?.asking === first, "an answer from a window that isn't asking is ignored")

        // Discarded (or saved): the sheet closes, and the next window asks.
        first.openedCard = nil
        app.quitReview?.answered(by: first, quitting: true)
        XCTAssertEqual(secondEditor.exitAwaitingAnswer, .quit)
        XCTAssertEqual(secondHost.broughtForward, 1)
        XCTAssertNil(cleanEditor.exitAwaitingAnswer, "nothing to ask about")

        // ⌘Q again while asking: the window asking comes forward again, and the answer still goes to the first.
        XCTAssertEqual(quit(app, [first, clean, second], replies: replies), .wait)
        XCTAssertEqual(secondHost.broughtForward, 2)
        XCTAssertEqual(replies.withLock { $0 }, [])

        app.quitReview?.answered(by: second, quitting: true)
        XCTAssertEqual(replies.withLock { $0 }, [true], "quits once every card is saved or discarded")
        XCTAssertNil(app.quitReview)
    }

    func testCancelOnAnyWindowCancelsQuittingAndKeepsTheChanges() async throws {
        let app = await makeApp()
        let (first, firstEditor) = try windowWithCard(app, edited: true)
        let (second, secondEditor) = try windowWithCard(app, edited: true)
        let replies = Locked<[Bool]>([])
        XCTAssertEqual(quit(app, [first, second], replies: replies), .wait)
        XCTAssertEqual(firstEditor.exitAwaitingAnswer, .quit)
        first.openedCard = nil
        app.quitReview?.answered(by: first, quitting: true)

        app.quitReview?.answered(by: second, quitting: false)

        XCTAssertEqual(replies.withLock { $0 }, [false])
        XCTAssertNil(app.quitReview)
        XCTAssertTrue(second.openedCardHasUnsavedChanges, "the draft is still there")
        XCTAssertEqual(secondEditor.draft.fields.description, "Not saved yet")

        // Quitting again asks again, once the dialog has gone.
        secondEditor.exitAwaitingAnswer = nil
        XCTAssertEqual(quit(app, [first, second], replies: replies), .wait)
        XCTAssertTrue(app.quitReview?.asking === second)
    }

    func testReadOnlyChangesBlockQuittingButCanOnlyBeDiscarded() async throws {
        let app = await makeApp()
        let (window, editor) = try windowWithCard(app, edited: true)
        StubURLProtocol.handler = { _ in StubResponse(error: URLError(.cannotConnectToHost)) }
        await app.refresh()
        await waitUntil { app.isReadOnly }

        XCTAssertEqual(ids(QuitReview.windowsBlocking(in: [window])), ids([window]), "kept offline too")
        XCTAssertFalse(editor.offersSave(readOnly: app.isReadOnly), "Discard and Cancel only")
        XCTAssertTrue(editor.offersSave(readOnly: false))
        let replies = Locked<[Bool]>([])
        XCTAssertEqual(quit(app, [window], replies: replies), .wait)
        XCTAssertEqual(editor.exitAwaitingAnswer, .quit)
    }

    func testASheetThatIsBusyCancelsQuittingWithoutAsking() async throws {
        let app = await makeApp()
        let (window, editor) = try windowWithCard(app, edited: true)
        let replies = Locked<[Bool]>([])

        let host = FakeWindowHost()
        window.host = host

        editor.isShowingOtherPresentation = true
        XCTAssertEqual(quit(app, [window], replies: replies), .cancel, "the New Label sheet, say, is showing")
        XCTAssertNil(editor.exitAwaitingAnswer)
        XCTAssertEqual(host.broughtForward, 1, "the window comes forward to finish what it's showing")

        editor.isShowingOtherPresentation = false
        editor.exitAwaitingAnswer = .close
        XCTAssertEqual(quit(app, [window], replies: replies), .cancel, "already asking about Escape")
        XCTAssertEqual(editor.exitAwaitingAnswer, .close)
        XCTAssertNil(app.quitReview)
    }

    func testSavingForQuittingSavesThenQuits() async throws {
        let app = await makeApp()
        let (window, editor) = try windowWithCard(app, edited: true)
        let replies = Locked<[Bool]>([])
        XCTAssertEqual(quit(app, [window], replies: replies), .wait)

        let saved = await editor.save(with: app, then: .quit)
        XCTAssertTrue(saved)
        XCTAssertEqual(server.value("description") as? String, "Not saved yet")
        XCTAssertEqual(replies.withLock { $0 }, [], "the sheet goes on to quit once it's saved")
        window.openedCard = nil
        app.quitReview?.answered(by: window, quitting: true)
        XCTAssertEqual(replies.withLock { $0 }, [true])
    }

    func testAFailedSaveForQuittingCancelsIt() async throws {
        let app = await makeApp()
        let (window, editor) = try windowWithCard(app, edited: true)
        let replies = Locked<[Bool]>([])
        XCTAssertEqual(quit(app, [window], replies: replies), .wait)
        StubURLProtocol.handler = { _ in .status(403) }

        let saved = await editor.save(with: app, then: .quit)

        XCTAssertFalse(saved)
        XCTAssertEqual(replies.withLock { $0 }, [false], "the app stays open")
        XCTAssertNil(app.quitReview)
        XCTAssertNotNil(editor.saveError, "and says why beside Save")
        XCTAssertTrue(window.openedCardHasUnsavedChanges)
    }

    func testAConflictWhenSavingForQuittingCancelsIt() async throws {
        let app = await makeApp()
        let (window, editor) = try windowWithCard(app, edited: true)
        let replies = Locked<[Bool]>([])
        XCTAssertEqual(quit(app, [window], replies: replies), .wait)
        server.change { $0["description"] = "Theirs" }

        let saved = await editor.save(with: app, then: .quit)

        XCTAssertFalse(saved)
        XCTAssertNotNil(editor.conflict, "the sheet asks which version to keep")
        XCTAssertEqual(replies.withLock { $0 }, [false], "the app stays open")
        XCTAssertEqual(editor.exitAfterSave, .close, "once settled, Save saves and doesn't quit")
        XCTAssertTrue(puts.isEmpty)
    }
}

/// Stands in for the window on screen.
@MainActor
private final class FakeWindowHost: BoardWindowHost {
    private(set) var broughtForward = 0

    func bringForward() {
        broughtForward += 1
    }
}

// MARK: - StubCardServer

/// A Deck server with boards 1 and 2, list 10 on board 1 holding card 5 and card 6. GETs answer with the cards as
/// they are now; a PUT to card 5 changes it, as Deck does (every field it's given), and moves it to the list in the
/// URL. Comments are posted as Deck would.
private final class StubCardServer: Sendable {
    let title = "Card"
    private let state = Locked<[String: Any]>([
        "id": 5, "title": "Card", "description": "", "stackId": 10, "order": 0, "archived": false, "owner": "rob",
        "type": "plain", "lastModified": 100,
    ])

    func change(_ body: (inout [String: Any]) -> Void) {
        state.withLock(body)
    }

    func value(_ key: String) -> Any? {
        state.withLock { $0[key] }
    }

    func card() throws -> Card {
        try JSONDecoder().decode(Card.self, from: json())
    }

    private func json() -> Data {
        state.withLock { (try? JSONSerialization.data(withJSONObject: $0)) ?? Data() }
    }

    private static let other = #"{"id": 6, "title": "Other", "stackId": 10, "order": 1, "archived": false}"#

    var handler: @Sendable (RecordedRequest) -> StubResponse {
        { [self] request in
            let path = request.path
            if path.hasSuffix("/boards") {
                return .json(
                    #"[{"id": 1, "title": "One", "archived": false}, {"id": 2, "title": "Two", "archived": false}]"#
                )
            }
            if path.hasSuffix("/boards/2/stacks") {
                return .json("[]")
            }
            if path.hasSuffix("/stacks") {
                let card = String(decoding: json(), as: UTF8.self)
                return .json(
                    #"[{"id": 10, "title": "To do", "boardId": 1, "order": 0, "cards": [\#(card), \#(Self.other)]}]"#
                )
            }
            if path.hasSuffix("/comments"), request.method == "POST" {
                let message = request.json?["message"] as? String ?? ""
                let comment: [String: Any] = [
                    "id": 1, "objectId": 5, "message": message, "actorId": "rob", "actorDisplayName": "Rob",
                    "creationDateTime": "2026-12-03T10:00:00+00:00", "mentions": [],
                ]
                let body = (try? JSONSerialization.data(withJSONObject: ["ocs": ["meta": [:], "data": comment]])) ??
                    Data()
                return StubResponse(body: body)
            }
            guard path.hasSuffix("/cards/5") else { return .status(404) }
            if request.method == "PUT", let sent = request.json {
                let listId = path.split(separator: "/").reversed().dropFirst(2).first.flatMap { Int($0) }
                change { card in
                    for key in ["title", "description", "type", "owner", "order", "duedate", "startdate", "done"] {
                        card[key] = sent[key] ?? NSNull()
                    }
                    card["stackId"] = listId ?? card["stackId"]
                    card["lastModified"] = (card["lastModified"] as? Int ?? 0) + 1
                }
            }
            return StubResponse(body: json())
        }
    }
}
