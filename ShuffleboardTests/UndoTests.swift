import Foundation
import XCTest
@testable import Shuffleboard

/// Undo and redo (#213): every change in the issue's table goes on the window's undo manager as one named action,
/// and undoing then redoing it leaves the server as it was before and after. A failed undo says so and is dropped;
/// the history is cleared when the board, the account or the connection changes; a text field's undo is left alone.
@MainActor
final class UndoTests: XCTestCase {
    private var deck: FakeDeck!
    private var manager: UndoManager!

    override func setUp() async throws {
        StubURLProtocol.reset()
        deck = FakeDeck()
        StubURLProtocol.handler = deck.handler
        manager = UndoManager()
        // The app's window groups by event; a test has no events, so each change is grouped by hand.
        manager.groupsByEvent = false
    }

    override func tearDown() async throws {
        StubURLProtocol.reset()
    }

    /// An `AppState` signed in to the fake server, and a window on board 1 with its lists loaded and `manager` as
    /// its undo manager.
    private func makeWindow() async -> (AppState, BoardWindow) {
        let app = AppState(
            credentialStore: InMemoryCredentialStore.signedIn(),
            session: StubURLProtocol.session(),
            openURL: { _ in }
        )
        app.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        await waitUntil { !app.isLoading && app.boards.count == 2 }
        let window = BoardWindow(app: app, boardId: 1)
        window.undo.manager = manager
        await app.loadStacks(boardId: 1)
        return (app, window)
    }

    private func card(_ id: Int, in window: BoardWindow) throws -> Card {
        try XCTUnwrap(window.stacks.lazy.flatMap(\.activeCards).first { $0.id == id })
    }

    /// Undoes the one change on the undo list, which is called `name`, and checks the server is back at `before`;
    /// then redoes it and checks the server is at `after` again.
    private func assertUndoAndRedo(
        _ name: String,
        in window: BoardWindow,
        before: FakeDeck.State,
        after: FakeDeck.State,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        XCTAssertNotEqual(before, after, "the change changed nothing", file: file, line: line)
        XCTAssertTrue(manager.canUndo, "nothing to undo", file: file, line: line)
        XCTAssertEqual(manager.undoActionName, name, file: file, line: line)

        manager.undo()
        await window.undo.finish()
        XCTAssertFalse(manager.canUndo, "the change registered more than one undo", file: file, line: line)
        XCTAssertEqual(deck.state, before, "undo didn't put the server back", file: file, line: line)
        XCTAssertTrue(manager.canRedo, "nothing to redo", file: file, line: line)
        XCTAssertEqual(manager.redoActionName, name, file: file, line: line)

        manager.redo()
        await window.undo.finish()
        XCTAssertEqual(deck.state, after, "redo didn't make the change again", file: file, line: line)
        XCTAssertTrue(manager.canUndo, "the redone change can't be undone", file: file, line: line)
        XCTAssertFalse(manager.canRedo, file: file, line: line)
        XCTAssertNil(window.app.actionError, file: file, line: line)
    }

    // MARK: - Every change in the table

    func testMovingACardToAnotherList() async {
        let (_, window) = await makeWindow()
        let before = deck.state
        await window.moveCard(100, from: 10, to: 11, at: 1, boardId: 1)
        XCTAssertEqual(deck.state.cards[100]?.stackId, 11)
        await assertUndoAndRedo("Move Card", in: window, before: before, after: deck.state)
        XCTAssertEqual(manager.undoMenuItemTitle, "Undo Move Card", "the Edit menu names the change")
    }

    func testMovingACardWithinItsList() async {
        let (_, window) = await makeWindow()
        let before = deck.state
        await window.moveCard(100, from: 10, to: 10, at: 2, boardId: 1)
        XCTAssertEqual(deck.titles(inList: 10), ["Two", "Three", "One"])
        await assertUndoAndRedo("Move Card", in: window, before: before, after: deck.state)
    }

    func testMovingTheSelectedCardFromTheKeyboard() async {
        let (_, window) = await makeWindow()
        let before = deck.state
        window.selectedCardId = 101
        await window.moveSelectedCard(.right)
        XCTAssertEqual(deck.state.cards[101]?.stackId, 11)
        await assertUndoAndRedo("Move Card", in: window, before: before, after: deck.state)
    }

    func testMovingACardToAnotherBoard() async {
        let (app, window) = await makeWindow()
        let other = BoardWindow(app: app, boardId: 2)
        let otherManager = UndoManager()
        otherManager.groupsByEvent = false
        other.undo.manager = otherManager
        await app.loadStacks(boardId: 2)
        let before = deck.state
        // Dragged from this window onto board 2's list in the other: the move is the other window's to undo.
        await other.moveCard(100, from: 10, to: 20, at: 0, boardId: 2)
        XCTAssertEqual(deck.state.cards[100]?.stackId, 20)
        XCTAssertFalse(window.stacks.contains { $0.cards?.contains { $0.id == 100 } == true }, "it left board 1")
        XCTAssertFalse(manager.canUndo)
        manager = otherManager
        await assertUndoAndRedo("Move Card", in: other, before: before, after: deck.state)
    }

    func testArchivingAndUnarchivingACard() async throws {
        let (_, window) = await makeWindow()
        let before = deck.state
        try await window.archive(card(100, in: window), boardId: 1)
        XCTAssertEqual(deck.state.cards[100]?.archived, true)
        await assertUndoAndRedo("Archive Card", in: window, before: before, after: deck.state)

        let archived = try XCTUnwrap(deck.card(100))
        manager.removeAllActions()
        let whileArchived = deck.state
        await window.unarchive(archived, boardId: 1)
        XCTAssertEqual(deck.state.cards[100]?.archived, false)
        await assertUndoAndRedo("Unarchive Card", in: window, before: whileArchived, after: deck.state)
    }

    func testMarkingDoneAndNotDone() async throws {
        let (_, window) = await makeWindow()
        let before = deck.state
        try await window.setDone(card(100, in: window), done: true, boardId: 1)
        XCTAssertNotNil(deck.state.cards[100]?.done)
        await assertUndoAndRedo("Mark as Done", in: window, before: before, after: deck.state)

        manager.removeAllActions()
        let whileDone = deck.state
        window.selectedCardId = 100
        await window.toggleSelectedCardDone()
        XCTAssertNil(deck.state.cards[100]?.done)
        await assertUndoAndRedo("Mark as Not Done", in: window, before: whileDone, after: deck.state)
    }

    func testRenamingACardInItsSheet() async throws {
        let (app, window) = await makeWindow()
        let before = deck.state
        let editor = try CardEditor(card: card(100, in: window), boardId: 1)
        editor.window = window
        editor.draft.fields.title = "Renamed"
        let saved = await editor.save(with: app)
        XCTAssertTrue(saved)
        XCTAssertEqual(deck.state.cards[100]?.title, "Renamed")
        await assertUndoAndRedo("Rename Card", in: window, before: before, after: deck.state)
    }

    func testOtherChangesSavedFromTheSheetAreOneEditCard() async throws {
        let (app, window) = await makeWindow()
        let before = deck.state
        let editor = try CardEditor(card: card(100, in: window), boardId: 1)
        editor.window = window
        editor.draft.fields.description = "Notes"
        editor.hasDueDate = true
        editor.dueDate = Date(timeIntervalSince1970: 1_800_086_400)
        editor.draft.fields.isDone = true
        let saved = await editor.save(with: app)
        XCTAssertTrue(saved)
        await assertUndoAndRedo("Edit Card", in: window, before: before, after: deck.state)
    }

    func testRenamingAList() async {
        let (_, window) = await makeWindow()
        let before = deck.state
        await window.renameList(11, on: 1, to: "  In progress ")
        XCTAssertEqual(deck.state.lists[11]?.title, "In progress")
        await assertUndoAndRedo("Rename List", in: window, before: before, after: deck.state)
    }

    func testMovingAList() async {
        let (_, window) = await makeWindow()
        let before = deck.state
        // List 10, first, dropped into the gap after the last list.
        await window.moveList(from: 0, to: 3, boardId: 1)
        XCTAssertEqual(deck.listOrder(board: 1), [11, 12, 10])
        await assertUndoAndRedo("Move List", in: window, before: before, after: deck.state)
        XCTAssertEqual(window.stacks.map(\.id), [11, 12, 10], "the board shows the server's order")
    }

    func testRenamingABoard() async throws {
        let (_, window) = await makeWindow()
        let before = deck.state
        try await window.editBoard(1, title: "Renamed board", color: "ff0000")
        XCTAssertEqual(deck.state.boards[1]?.title, "Renamed board")
        await assertUndoAndRedo("Rename Board", in: window, before: before, after: deck.state)
    }

    func testRecolouringABoardIsEditBoard() async throws {
        let (_, window) = await makeWindow()
        let before = deck.state
        try await window.editBoard(1, title: "One", color: "31cc7c")
        await assertUndoAndRedo("Edit Board", in: window, before: before, after: deck.state)
    }

    func testDeletingABoard() async {
        let (app, window) = await makeWindow()
        let before = deck.state
        // Not the window's own board, which would close it (and with it the history).
        await window.deleteBoard(2)
        XCTAssertTrue(deck.state.boards[2]?.deleted == true)
        await assertUndoAndRedo("Delete Board", in: window, before: before, after: deck.state)
        XCTAssertTrue(app.deletedBoards.contains { $0.id == 2 }, "redone: in Recently Deleted again")
    }

    func testDeletingTheWindowsOwnBoardCanBeUndoneToo() async {
        let (app, window) = await makeWindow()
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        await window.deleteBoard(1)
        XCTAssertEqual(window.selectedBoardId, 2, "the window opened another board")
        XCTAssertEqual(manager.undoActionName, "Delete Board", "the board's own changes went with it")
        manager.undo()
        await window.undo.finish()
        XCTAssertFalse(deck.state.boards[1]?.deleted == true)
        XCTAssertTrue(app.canOpen(1))
        XCTAssertFalse(manager.canUndo)
    }

    func testAddingAndRemovingALabel() async throws {
        let (_, window) = await makeWindow()
        let before = deck.state
        try await window.setLabel(7, on: card(100, in: window), boardId: 1, added: true)
        XCTAssertEqual(deck.state.cards[100]?.labels, [7])
        await assertUndoAndRedo("Add Label", in: window, before: before, after: deck.state)

        manager.removeAllActions()
        let labelled = deck.state
        try await window.setLabel(7, on: card(100, in: window), boardId: 1, added: false)
        await assertUndoAndRedo("Remove Label", in: window, before: labelled, after: deck.state)
    }

    func testAssigningAndUnassigningSomeone() async throws {
        let (_, window) = await makeWindow()
        let before = deck.state
        try await window.assign(DeckUser(uid: "alice", displayname: "Alice"), to: card(100, in: window), boardId: 1)
        XCTAssertEqual(deck.state.cards[100]?.assignees, ["alice": 0])
        await assertUndoAndRedo("Assign Person", in: window, before: before, after: deck.state)

        manager.removeAllActions()
        let assigned = deck.state
        let card = try card(100, in: window)
        let assignment = try XCTUnwrap(card.assignments.first)
        await window.unassign(assignment, from: card, boardId: 1)
        XCTAssertEqual(deck.state.cards[100]?.assignees, [:])
        await assertUndoAndRedo("Unassign Person", in: window, before: assigned, after: deck.state)
    }

    func testAGroupsAssignmentComesBackAsAGroup() async throws {
        deck.update { $0.cards[100]?.assignees = ["designers": 1] }
        let (_, window) = await makeWindow()
        let card = try card(100, in: window)
        let assignment = try XCTUnwrap(card.assignments.first)
        await window.unassign(assignment, from: card, boardId: 1)
        manager.undo()
        await window.undo.finish()
        XCTAssertEqual(deck.state.cards[100]?.assignees, ["designers": 1])
    }

    // MARK: - Rules

    func testNothingIsRecordedWhenTheChangeFails() async {
        let (app, window) = await makeWindow()
        deck.update { $0.failing = true }
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        XCTAssertNotNil(app.actionError)
        XCTAssertFalse(manager.canUndo)
    }

    func testAnUndoThatFailsSaysSoAndIsDropped() async {
        let (app, window) = await makeWindow()
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        // Deleted in the browser meanwhile.
        deck.update { $0.cards[100] = nil }
        let requests = StubURLProtocol.requests.count

        manager.undo()
        await window.undo.finish()

        XCTAssertEqual(app.actionError?.hasPrefix("Couldn't undo the change."), true, "\(app.actionError ?? "")")
        XCTAssertFalse(manager.canUndo)
        XCTAssertFalse(manager.canRedo, "the failed change isn't offered again")
        let sent = StubURLProtocol.requests.dropFirst(requests).filter { $0.path.hasSuffix("/reorder") }
        XCTAssertEqual(sent.count, 1, "tried once, not again")
    }

    func testUndoingACardEditLeavesAFieldChangedElsewhereAlone() async throws {
        let (app, window) = await makeWindow()
        try await window.setDone(card(100, in: window), done: true, boardId: 1)
        let editor = try CardEditor(card: card(101, in: window), boardId: 1)
        editor.window = window
        editor.draft.fields.title = "Mine"
        _ = await editor.save(with: app)
        deck.update { $0.cards[101]?.title = "Theirs" }
        let requests = StubURLProtocol.requests.count

        manager.undo()
        await window.undo.finish()

        let sent = StubURLProtocol.requests.dropFirst(requests).filter { $0.path.hasSuffix("/cards/101") }
        XCTAssertEqual(sent.map(\.method), ["GET"], "the card is read first, and isn't sent back")
        XCTAssertEqual(deck.state.cards[101]?.title, "Theirs")
        XCTAssertEqual(app.actionError, "Couldn't undo the change. \(AppState.cardChangedElsewhereMessage)")
        XCTAssertFalse(manager.canRedo)
        XCTAssertEqual(manager.undoActionName, "Mark as Done", "the change before it can still be undone")
    }

    func testUndoingACardEditKeepsOtherFieldsChangedElsewhere() async throws {
        let (app, window) = await makeWindow()
        let editor = try CardEditor(card: card(100, in: window), boardId: 1)
        editor.window = window
        editor.draft.fields.title = "Mine"
        _ = await editor.save(with: app)
        deck.update { $0.cards[100]?.description = "Written in the browser" }

        manager.undo()
        await window.undo.finish()

        XCTAssertEqual(deck.state.cards[100]?.title, "One")
        XCTAssertEqual(deck.state.cards[100]?.description, "Written in the browser")
    }

    func testUndosAreSentOneAfterAnotherInOrder() async {
        let (_, window) = await makeWindow()
        let before = deck.state
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        await window.moveCard(100, from: 11, to: 12, at: 0, boardId: 1)
        deck.update { $0.delay = 0.05 }
        manager.undo()
        manager.undo()
        await window.undo.finish()
        XCTAssertEqual(deck.state, before, "both undone, the last first")
        XCTAssertFalse(manager.canUndo)
        XCTAssertEqual(window.stacks.first?.activeCards.map(\.id), [100, 101, 102])
    }

    func testOpeningAnotherBoardClearsTheHistory() async {
        let (_, window) = await makeWindow()
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        window.selectedBoardId = 2
        XCTAssertFalse(manager.canUndo)
    }

    func testSwitchingAccountsClearsTheHistory() async {
        let store = InMemoryCredentialStore.signedIn("rob", "alice")
        let app = AppState(credentialStore: store, session: StubURLProtocol.session(), openURL: { _ in })
        await waitUntil { !app.isLoading && app.boards.count == 2 }
        let window = BoardWindow(app: app, boardId: 1)
        window.undo.manager = manager
        await app.loadStacks(boardId: 1)
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        XCTAssertTrue(manager.canUndo)

        guard let alice = app.accounts.first(where: { $0.username == "alice" }) else {
            return XCTFail("No second account")
        }
        await app.switchAccount(to: alice)
        XCTAssertFalse(manager.canUndo)
    }

    func testClosingTheWindowClearsTheHistory() async {
        let (app, window) = await makeWindow()
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        app.windowClosed(window)
        XCTAssertFalse(manager.canUndo)
    }

    func testLosingTheServerClearsTheHistoryAndRecordsNothing() async {
        let (app, window) = await makeWindow()
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        deck.update { $0.unreachable = true }
        await app.refreshIfChanged()
        XCTAssertTrue(app.isReadOnly)
        XCTAssertFalse(manager.canUndo, "read-only: Edit > Undo is off")

        window.undo.record(.moveCard(100, from: CardPosition(boardId: 1, stackId: 10, index: 0), to: CardPosition(
            boardId: 1,
            stackId: 11,
            index: 0
        )))
        XCTAssertFalse(manager.canUndo)
    }

    func testMaintenanceModeClearsTheHistory() async {
        let (app, window) = await makeWindow()
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        deck.update { $0.maintenance = true }
        await app.refreshIfChanged()
        XCTAssertEqual(app.connectionProblem, .maintenance)
        XCTAssertFalse(manager.canUndo)
    }

    func testClearingLeavesATextFieldsUndoAlone() async {
        let (_, window) = await makeWindow()
        let field = TextStorage()
        let typingUndone = Locked(false)
        await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1)
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: field) { _ in typingUndone.withLock { $0 = true } }
        manager.setActionName("Typing")
        manager.endUndoGrouping()

        window.undo.clear()

        XCTAssertEqual(manager.undoActionName, "Typing")
        manager.undo()
        XCTAssertTrue(typingUndone.withLock { $0 })
        XCTAssertFalse(manager.canUndo, "the board's change was cleared")
    }

    func testAChangeFinishedAfterTheBoardWasClosedIsNotRecorded() async {
        let (_, window) = await makeWindow()
        deck.update { $0.delay = 0.2 }
        let move = Task { await window.moveCard(100, from: 10, to: 11, at: 0, boardId: 1) }
        await sleep(seconds: 0.05)
        window.selectedBoardId = 2
        _ = await move.value
        XCTAssertFalse(manager.canUndo)
    }
}

/// What a text field's typing registers its undo against.
private final class TextStorage: Sendable {}

// MARK: - FakeDeck

/// A small Deck server for undo: boards 1 and 2; board 1 has lists 10, 11 and 12 (cards 100, 101 and 102 in list
/// 10, card 110 in list 11) and label 7; board 2 has list 20. It moves, archives, labels, assigns, renames and deletes
/// as Deck does, through the documented API, and keeps what it holds in `state` to compare.
private final class FakeDeck: Sendable {
    struct Board: Equatable {
        var title: String
        var color: String
        var deleted = false
    }

    struct List: Equatable {
        var boardId: Int
        var title: String
        var order: Int
    }

    struct FakeCard: Equatable {
        var title: String
        var stackId: Int
        var order: Int
        var description = ""
        var duedate: String?
        var done: String?
        var archived = false
        var labels: [Int] = []
        /// Participant id to assignment type.
        var assignees: [String: Int] = [:]
    }

    struct State: Equatable {
        var boards: [Int: Board] = [
            1: Board(title: "One", color: "ff0000"),
            2: Board(title: "Two", color: "00ff00"),
        ]
        var lists: [Int: List] = [
            10: List(boardId: 1, title: "To do", order: 0),
            11: List(boardId: 1, title: "Doing", order: 1),
            12: List(boardId: 1, title: "Done", order: 2),
            20: List(boardId: 2, title: "Inbox", order: 0),
        ]
        var cards: [Int: FakeCard] = [
            100: FakeCard(title: "One", stackId: 10, order: 0),
            101: FakeCard(title: "Two", stackId: 10, order: 1),
            102: FakeCard(title: "Three", stackId: 10, order: 2),
            110: FakeCard(title: "Doing it", stackId: 11, order: 0),
        ]
        /// Every change is refused with a 500.
        var failing = false
        /// Every request fails as if the server were down.
        var unreachable = false
        var maintenance = false
        /// Seconds to wait before answering.
        var delay: TimeInterval = 0

        /// The cards of each list in order, rather than their order numbers: Deck numbers a list's cards again when
        /// one is moved into it, but leaves a gap in the list it came from.
        var sequences: [Int: [Int]] {
            Dictionary(grouping: cards.filter { !$0.value.archived }, by: \.value.stackId).mapValues { cards in
                cards.sorted { ($0.value.order, $0.key) < ($1.value.order, $1.key) }.map(\.key)
            }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            let unordered = { (state: Self) in state.cards.mapValues { card in
                var card = card
                card.order = 0
                return card
            } }
            return lhs.boards == rhs.boards && lhs.lists == rhs.lists && unordered(lhs) == unordered(rhs)
                && lhs.sequences == rhs.sequences
        }
    }

    private let locked = Locked(State())

    var state: State {
        locked.withLock { $0 }
    }

    func update(_ change: (inout State) -> Void) {
        locked.withLock(change)
    }

    func titles(inList list: Int) -> [String] {
        state.cards.values.filter { $0.stackId == list && !$0.archived }.sorted { $0.order < $1.order }.map(\.title)
    }

    func listOrder(board: Int) -> [Int] {
        state.lists.filter { $0.value.boardId == board }.sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    func card(_ id: Int) -> Card? {
        guard let json = locked.withLock({ Self.cardJSON(id, in: $0) }),
              let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(Card.self, from: data)
    }

    var handler: @Sendable (RecordedRequest) -> StubResponse {
        { [self] request in
            let parts = request.path.split(separator: "/").map(String.init)
            guard let api = parts.firstIndex(of: "v1.0") else { return .status(404) }
            let path = Array(parts[(api + 1)...])
            return locked.withLock { state in
                var response = Self.answer(request, path: path, state: &state)
                response.delay = state.delay
                return response
            }
        }
    }

    // MARK: Answering

    private static func answer(_ request: RecordedRequest, path: [String], state: inout State) -> StubResponse {
        if state.unreachable {
            return StubResponse(error: URLError(.cannotConnectToHost))
        }
        if state.maintenance {
            return .maintenance(request)
        }
        if state.failing, request.method != "GET" {
            return .status(500)
        }
        let body = request.json ?? [:]
        let ids = path.compactMap { Int($0) }
        switch (request.method, path.count) {
        case ("GET", 1):
            return json(state.boards.keys.sorted().map { boardJSON($0, in: state) })

        case ("PUT", 2):
            state.boards[ids[0]]?.title = body["title"] as? String ?? ""
            state.boards[ids[0]]?.color = body["color"] as? String ?? ""
            return json(boardJSON(ids[0], in: state))

        case ("DELETE", 2):
            state.boards[ids[0]]?.deleted = true
            return json(boardJSON(ids[0], in: state))

        case ("POST", 3) where path[2] == "undo_delete":
            state.boards[ids[0]]?.deleted = false
            return json([:])

        case ("GET", 3) where path[2] == "stacks":
            return json(stacksJSON(board: ids[0], in: state))

        case ("PUT", 4):
            state.lists[ids[1]]?.title = body["title"] as? String ?? ""
            state.lists[ids[1]]?.order = body["order"] as? Int ?? 0
            let list = state.lists[ids[1]]
            return json(["id": ids[1], "title": list?.title ?? "", "boardId": ids[0], "order": list?.order ?? 0])

        default:
            return cardAnswer(request.method, path: path, ids: ids, body: body, state: &state)
        }
    }

    /// boards/{b}/stacks/{s}/cards/{c}[/action]
    private static func cardAnswer(
        _ method: String,
        path: [String],
        ids: [Int],
        body: [String: Any],
        state: inout State
    )
        -> StubResponse {
        guard ids.count == 3, state.cards[ids[2]] != nil else { return .status(404) }
        let id = ids[2]
        let action = path.count == 7 ? path[6] : nil
        switch (method, action) {
        case ("GET", nil):
            break

        case ("PUT", nil):
            state.cards[id]?.title = body["title"] as? String ?? ""
            state.cards[id]?.description = body["description"] as? String ?? ""
            state.cards[id]?.duedate = body["duedate"] as? String
            state.cards[id]?.done = body["done"] as? String
            state.cards[id]?.stackId = ids[1]

        case ("PUT", "reorder"):
            move(id, to: body["stackId"] as? Int ?? ids[1], at: body["order"] as? Int ?? 0, in: &state)
            return json([:])

        case ("PUT", "archive"), ("PUT", "unarchive"):
            state.cards[id]?.archived = action == "archive"

        case ("PUT", "assignLabel"), ("PUT", "removeLabel"):
            let label = body["labelId"] as? Int ?? 0
            state.cards[id]?.labels.removeAll { $0 == label }
            if action == "assignLabel" {
                state.cards[id]?.labels.append(label)
            }

        case ("PUT", "assignUser"):
            state.cards[id]?.assignees[body["userId"] as? String ?? ""] = body["type"] as? Int ?? 0

        case ("PUT", "unassignUser"):
            state.cards[id]?.assignees[body["userId"] as? String ?? ""] = nil

        default:
            return .status(404)
        }
        return json(cardJSON(id, in: state) ?? [:])
    }

    /// Deck's reorder: the card goes to position `index` among the list's cards, which are numbered again.
    private static func move(_ id: Int, to stackId: Int, at index: Int, in state: inout State) {
        var others = state.cards.filter { $0.key != id && $0.value.stackId == stackId && !$0.value.archived }
            .sorted { ($0.value.order, $0.key) < ($1.value.order, $1.key) }.map(\.key)
        others.insert(id, at: min(max(index, 0), others.count))
        state.cards[id]?.stackId = stackId
        for (order, card) in others.enumerated() {
            state.cards[card]?.order = order
        }
    }

    // MARK: JSON

    private static func json(_ object: Any) -> StubResponse {
        StubResponse(body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    private static func boardJSON(_ id: Int, in state: State) -> [String: Any] {
        let board = state.boards[id] ?? Board(title: "", color: "")
        return [
            "id": id, "title": board.title, "color": board.color, "archived": false,
            "deletedAt": board.deleted ? 1_800_000_000 : 0,
            "labels": id == 1 ? [["id": 7, "title": "Red", "color": "ff0000"]] : [],
        ]
    }

    private static func stacksJSON(board: Int, in state: State) -> [[String: Any]] {
        state.lists.filter { $0.value.boardId == board }.sorted { $0.key < $1.key }.map { id, list in
            let cards = state.cards.filter { $0.value.stackId == id && !$0.value.archived }.keys.sorted()
            return [
                "id": id, "title": list.title, "boardId": board, "order": list.order,
                "cards": cards.compactMap { cardJSON($0, in: state) },
            ]
        }
    }

    private static func cardJSON(_ id: Int, in state: State) -> [String: Any]? {
        guard let card = state.cards[id] else { return nil }
        var json: [String: Any] = [
            "id": id, "title": card.title, "description": card.description, "stackId": card.stackId,
            "order": card.order, "archived": card.archived, "type": "plain", "owner": "rob",
            "labels": card.labels.map { ["id": $0, "title": "Red", "color": "ff0000"] },
            "assignedUsers": card.assignees.sorted { $0.key < $1.key }.enumerated().map { index, entry in
                [
                    "id": index + 1, "type": entry.value,
                    "participant": ["primaryKey": entry.key, "uid": entry.key, "displayname": entry.key],
                ] as [String: Any]
            },
        ]
        json["duedate"] = card.duedate
        json["done"] = card.done
        return json
    }
}
