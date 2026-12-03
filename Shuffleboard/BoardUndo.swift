import Foundation
#if canImport(AppKit)
import AppKit // TEMP-DIAG
#endif

// MARK: - BoardUndo

/// Undo and redo of the changes made in a window (#213): moving, archiving, marking done, renaming, labelling and
/// assigning cards; renaming and moving lists; renaming and deleting boards. Each change goes on the window's own
/// `UndoManager`, so Edit > Undo and Redo, their titles ("Undo Move Card") and ⌘Z / ⇧⌘Z work as everywhere else on
/// the Mac, and typing in a text field keeps its own undo on top of them.
///
/// Undoing sends the opposite change to the server, one at a time, in the order asked. One that fails (the card was
/// changed or deleted elsewhere meanwhile) says so in the banner and is dropped, with its redo; it isn't tried again.
/// The window's changes are forgotten when it opens another board or closes, when the account changes, and when the
/// server can't be reached or is in maintenance, since nothing can be changed then.
@MainActor
final class BoardUndo {
    /// The window's undo manager, set by the window's view; nothing is recorded without one. Not kept: the window
    /// owns it.
    weak var manager: UndoManager? {
        didSet {
            if manager !== oldValue {
                clear(from: oldValue)
            }
        }
    }

    private let app: AppState
    /// What an undo manager entry of ours is registered against (an undo manager doesn't keep its targets), so one
    /// can be removed without touching the others, or a text field's typing.
    private final class Entry: Sendable {}

    private var entries: [ObjectIdentifier: Entry] = [:]
    /// The undo or redo being sent, and those waiting for it.
    private var work: Task<Void, Never>?
    /// Incremented by `clear`, so work queued before it isn't sent and actions done before it aren't recorded.
    private var generation = 0

    init(app: AppState) {
        self.app = app
    }

    /// Where the window's undo history is: taken before an action, so `record(_:since:)` can leave out an action
    /// that finished after the history was cleared (the window moved to another board meanwhile, say).
    struct Mark: Equatable {
        fileprivate let generation: Int
    }

    var mark: Mark {
        Mark(generation: generation)
    }

    /// Puts `change`, just made on the server, on the window's undo list. With `since`, only if the history hasn't
    /// been cleared since then.
    func record(_ change: UndoableChange, since mark: Mark? = nil) {
        guard let manager, !app.isReadOnly, mark.map({ $0.generation == generation }) ?? true else { return }
        let entry = Entry()
        entries[ObjectIdentifier(entry)] = entry
        manager.beginUndoGrouping()
        register(change, undoing: true, entry: entry, on: manager)
        manager.endUndoGrouping()
        #if canImport(AppKit)
        diagnose(manager) // TEMP-DIAG
        #endif
    }

    #if canImport(AppKit)
    // TEMP-DIAG: remove before merging.
    private func diagnose(_ manager: UndoManager) {
        let key = NSApp.keyWindow
        let main = NSApp.mainWindow
        NSLog(
            "UNDO-DIAG mgr=%p name=%@ title=%@ level=%ld byEvent=%d keyMgr=%p mainMgr=%p keyWin=%@ responder=%@",
            unsafeBitCast(manager, to: Int.self),
            manager.undoActionName,
            manager.undoMenuItemTitle,
            manager.groupingLevel,
            manager.groupsByEvent ? 1 : 0,
            key?.undoManager.map { unsafeBitCast($0, to: Int.self) } ?? 0,
            main?.undoManager.map { unsafeBitCast($0, to: Int.self) } ?? 0,
            String(describing: key.map { type(of: $0) }),
            String(describing: key?.firstResponder.map { type(of: $0) })
        )
        if let edit = NSApp.mainMenu?.items.first(where: { $0.submenu?.items.contains { $0.action == Selector(("undo:")) } == true }) {
            for item in edit.submenu?.items.prefix(3) ?? [] {
                NSLog(
                    "UNDO-DIAG item title=%@ action=%@ target=%@ enabled=%d",
                    item.title,
                    item.action.map(NSStringFromSelector) ?? "nil",
                    String(describing: item.target.map { type(of: $0) }),
                    item.isEnabled ? 1 : 0
                )
            }
        }
        let target = NSApp.target(forAction: Selector(("undo:")))
        NSLog("UNDO-DIAG undo: goes to %@", String(describing: target.map { type(of: $0) }))
    }
    #endif

    /// Forgets every change made in the window, and the undo or redo waiting to be sent.
    func clear() {
        clear(from: manager)
    }

    /// Waits for the undo or redo being sent, and any waiting; for tests.
    func finish() async {
        await work?.value
    }

    private func clear(from manager: UndoManager?) {
        generation += 1
        for entry in entries.values {
            manager?.removeAllActions(withTarget: entry)
        }
        entries = [:]
    }

    /// Registers the undo (with `undoing`) or the redo of `change`.
    private func register(_ change: UndoableChange, undoing: Bool, entry: Entry, on manager: UndoManager) {
        manager.registerUndo(withTarget: entry) { [weak self] entry in
            // The undo manager calls this on the main thread, from Edit > Undo or Redo.
            MainActor.assumeIsolated {
                self?.perform(change, undoing: undoing, entry: entry)
            }
        }
        manager.setActionName(change.name)
    }

    /// Undoes or redoes `change`: registers the opposite straight away, as the undo manager expects while it's
    /// undoing or redoing, then sends the change once the one before it has gone.
    private func perform(_ change: UndoableChange, undoing: Bool, entry: Entry) {
        guard let manager else { return }
        register(change, undoing: !undoing, entry: entry, on: manager)
        let queued = generation
        let previous = work
        work = Task { [weak self, app] in
            await previous?.value
            guard let self, generation == queued else { return }
            let made = await app.apply(
                undoing ? change.undo : change.redo,
                while: undoing ? .undoing : .redoing
            )
            if !made, generation == queued {
                drop(entry)
            }
        }
    }

    /// Takes a change that couldn't be undone or redone off the window's lists, so it isn't tried again.
    private func drop(_ entry: Entry) {
        manager?.removeAllActions(withTarget: entry)
        entries[ObjectIdentifier(entry)] = nil
    }
}

// MARK: - Changes that can be undone

/// The window's actions that change the server and can be undone (#213): each makes the change through `AppState`
/// and, once the server has it, puts it on the window's undo list.
extension BoardWindow {
    /// Moves card `cardId` to position `order` of list `toStackId` on board `boardId` (which may be another board's
    /// card, dragged in from another window). Returns whether it was moved.
    @discardableResult
    func moveCard(_ cardId: Int, from fromStackId: Int, to toStackId: Int, at order: Int, boardId: Int) async -> Bool {
        let mark = undo.mark
        let before = app.position(ofCard: cardId)
        guard await app.reorderCard(
            boardId: boardId,
            fromStackId: fromStackId,
            cardId: cardId,
            toStackId: toStackId,
            order: order
        ) else { return false }
        if let before {
            let after = CardPosition(boardId: boardId, stackId: toStackId, index: order)
            undo.record(.moveCard(cardId, from: before, to: after), since: mark)
        }
        return true
    }

    /// Marks `card` done or not done.
    func setDone(_ card: Card, done: Bool, boardId: Int) async {
        let mark = undo.mark
        guard await app.setCardDone(boardId: boardId, card: card, done: done) else { return }
        var after = CardEdits(card: card)
        after.isDone = done
        undo.record(
            .cardFields(CardReference(card, boardId: boardId), before: CardEdits(card: card), after: after),
            since: mark
        )
    }

    /// Archives `card`; returns whether it was archived.
    @discardableResult
    func archive(_ card: Card, boardId: Int) async -> Bool {
        let mark = undo.mark
        guard await app.archiveCard(card, boardId: boardId) else { return false }
        undo.record(.archiveCard(card, boardId: boardId, archived: true), since: mark)
        return true
    }

    /// Puts archived `card` back on its list; returns whether it was.
    @discardableResult
    func unarchive(_ card: Card, boardId: Int) async -> Bool {
        let mark = undo.mark
        guard await app.unarchiveCard(card, boardId: boardId) else { return false }
        undo.record(.archiveCard(card, boardId: boardId, archived: false), since: mark)
        return true
    }

    /// Records changes to card `cardId`'s fields saved from its sheet, from `before` to `after` (#211).
    func cardWasSaved(cardId: Int, boardId: Int, stackId: Int, before: CardEdits, after: CardEdits) {
        guard CardField.allCases.contains(where: { before.differs(from: after, in: $0) }) else { return }
        let card = CardReference(id: cardId, boardId: boardId, stackId: stackId)
        undo.record(.cardFields(card, before: before, after: after))
    }

    /// Puts label `labelId` on `card`, or takes it off.
    func setLabel(_ labelId: Int, on card: Card, boardId: Int, added: Bool) async {
        let mark = undo.mark
        let changed: Bool = if added {
            await app.assignLabel(boardId: boardId, stackId: card.stackId, cardId: card.id, labelId: labelId)
        } else {
            await app.removeLabel(boardId: boardId, stackId: card.stackId, cardId: card.id, labelId: labelId)
        }
        guard changed else { return }
        undo.record(.label(labelId, card: CardReference(card, boardId: boardId), added: added), since: mark)
    }

    /// Assigns `user` to `card`.
    func assign(_ user: DeckUser, to card: Card, boardId: Int) async {
        let mark = undo.mark
        guard await app.assignUser(user, boardId: boardId, card: card) else { return }
        undo.record(
            .assignee(
                user.uid,
                type: CardAssignment.userType,
                card: CardReference(card, boardId: boardId),
                assigned: true
            ),
            since: mark
        )
    }

    /// Removes `assignment` from `card`.
    func unassign(_ assignment: CardAssignment, from card: Card, boardId: Int) async {
        let mark = undo.mark
        guard await app.unassign(assignment, boardId: boardId, card: card) else { return }
        undo.record(
            .assignee(
                assignment.participant.uid,
                type: assignment.type,
                card: CardReference(card, boardId: boardId),
                assigned: false
            ),
            since: mark
        )
    }

    /// Renames list `stackId` on board `boardId`.
    func renameList(_ stackId: Int, on boardId: Int, to title: String) async {
        let mark = undo.mark
        guard let before = app.lists[boardId]?.stacks.first(where: { $0.id == stackId })?.title,
              await app.renameStack(boardId: boardId, stackId: stackId, title: title) else { return }
        let after = app.lists[boardId]?.stacks.first { $0.id == stackId }?.title
            ?? title.trimmingCharacters(in: .whitespacesAndNewlines)
        undo.record(.renameList(boardId: boardId, stackId: stackId, from: before, to: after), since: mark)
    }

    /// Moves the list at `fromIndex` into the gap before the list at `toIndex` (or after the last, at the count).
    func moveList(from fromIndex: Int, to toIndex: Int, boardId: Int) async {
        let mark = undo.mark
        guard let stacks = app.lists[boardId]?.stacks, stacks.indices.contains(fromIndex),
              await app.reorderStacks(boardId: boardId, fromIndex: fromIndex, toIndex: toIndex) else { return }
        let landed = toIndex > fromIndex ? toIndex - 1 : toIndex
        undo.record(
            .moveList(boardId: boardId, stackId: stacks[fromIndex].id, from: fromIndex, to: landed),
            since: mark
        )
    }

    /// Renames and recolours board `id`. Throws a `FailureMessage` for the edit sheet to show.
    func editBoard(_ id: Int, title: String, color: String) async throws {
        let mark = undo.mark
        let board = app.boards.first { $0.id == id }
        try await app.updateBoard(id: id, title: title, color: color)
        guard let board, let saved = app.boards.first(where: { $0.id == id }) else { return }
        let before = BoardLook(title: board.title, color: board.color ?? color)
        let after = BoardLook(title: saved.title, color: saved.color ?? color)
        guard before != after else { return }
        undo.record(.editBoard(id: id, from: before, to: after), since: mark)
    }

    /// Deletes board `id`, to Recently Deleted.
    func deleteBoard(_ id: Int) async {
        // Not since a mark: deleting the board this window shows opens another, which clears the history.
        guard await app.deleteBoard(id: id) else { return }
        undo.record(.deleteBoard(id: id))
    }
}
