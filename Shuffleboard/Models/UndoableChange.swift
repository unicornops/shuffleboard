import Foundation

// MARK: - ServerChange

/// A change to make on the server, as undo or redo sends it (#213). Each one says what the board should end up like
/// rather than what to do from where it is now ("card 5 at position 2 of list 10", not "move card 5 down"), so it
/// still means the same once the board has been reloaded.
enum ServerChange: Sendable {
    /// Card `cardId` to `position`.
    case moveCard(cardId: Int, to: CardPosition)
    /// `card` archived or put back on its list.
    case archiveCard(Card, boardId: Int, archived: Bool)
    /// The card's own fields, from `from` (as the server should have them now) to `to`. Only the fields that differ
    /// are sent, onto the card as the server has it, and only if the server still has `from` in them (#211).
    case cardFields(CardReference, from: CardEdits, to: CardEdits)
    /// List `stackId` renamed `title`.
    case renameList(boardId: Int, stackId: Int, title: String)
    /// List `stackId` to position `index` among the board's lists.
    case moveList(boardId: Int, stackId: Int, index: Int)
    /// Board `id` with `title` and `color`.
    case editBoard(id: Int, title: String, color: String)
    /// Board `id` deleted (to Recently Deleted), or restored.
    case deleteBoard(id: Int, deleted: Bool)
    /// Label `labelId` on the card, or off it.
    case label(Int, card: CardReference, added: Bool)
    /// Participant `userId` (of assignment type `type`) assigned to the card, or not.
    case assignee(userId: String, type: Int, card: CardReference, assigned: Bool)
}

// MARK: - UndoableChange

/// A change the user made on the server, which Edit > Undo takes back and Edit > Redo makes again (#213).
struct UndoableChange: Sendable {
    /// What the Edit menu calls it: "Undo Move Card", "Redo Move Card".
    let name: String
    /// Takes the change back.
    let undo: ServerChange
    /// Makes the change again.
    let redo: ServerChange
}

extension UndoableChange {
    /// Card `cardId` moved from `from` to `to`.
    static func moveCard(_ cardId: Int, from: CardPosition, to: CardPosition) -> Self {
        Self(
            name: String(localized: "Move Card", comment: "Undo and redo name: Edit > Undo Move Card."),
            undo: .moveCard(cardId: cardId, to: from),
            redo: .moveCard(cardId: cardId, to: to)
        )
    }

    /// `card` archived, or unarchived.
    static func archiveCard(_ card: Card, boardId: Int, archived: Bool) -> Self {
        let name = if archived {
            String(localized: "Archive Card")
        } else {
            String(localized: "Unarchive Card", comment: "Undo and redo name: Edit > Undo Unarchive Card.")
        }
        return Self(
            name: name,
            undo: .archiveCard(card, boardId: boardId, archived: !archived),
            redo: .archiveCard(card, boardId: boardId, archived: archived)
        )
    }

    /// The card's fields changed from `before` to `after`: marked done or not done, renamed, or edited in its sheet.
    /// Named after what changed.
    static func cardFields(_ card: CardReference, before: CardEdits, after: CardEdits) -> Self {
        let changed = CardField.allCases.filter { before.differs(from: after, in: $0) }
        let name = switch changed {
        case [.done] where after.isDone:
            String(localized: "Mark as Done")

        case [.done]:
            String(localized: "Mark as Not Done")

        case [.title]:
            String(localized: "Rename Card", comment: "Undo and redo name: Edit > Undo Rename Card.")

        default:
            String(localized: "Edit Card")
        }
        return Self(
            name: name,
            undo: .cardFields(card, from: after, to: before),
            redo: .cardFields(card, from: before, to: after)
        )
    }

    /// List `stackId` renamed from `before` to `after`.
    static func renameList(boardId: Int, stackId: Int, from before: String, to after: String) -> Self {
        Self(
            name: String(localized: "Rename List"),
            undo: .renameList(boardId: boardId, stackId: stackId, title: before),
            redo: .renameList(boardId: boardId, stackId: stackId, title: after)
        )
    }

    /// List `stackId` moved from position `from` to position `to` among the board's lists.
    static func moveList(boardId: Int, stackId: Int, from: Int, to: Int) -> Self {
        Self(
            name: String(localized: "Move List", comment: "Undo and redo name: Edit > Undo Move List."),
            undo: .moveList(boardId: boardId, stackId: stackId, index: from),
            redo: .moveList(boardId: boardId, stackId: stackId, index: to)
        )
    }

    /// Board `id`'s title and colour changed. "Rename Board" if only the title did.
    static func editBoard(id: Int, from before: BoardLook, to after: BoardLook) -> Self {
        let name = if before.title != after.title, before.color.lowercased() == after.color.lowercased() {
            String(localized: "Rename Board", comment: "Undo and redo name: Edit > Undo Rename Board.")
        } else {
            String(localized: "Edit Board")
        }
        return Self(
            name: name,
            undo: .editBoard(id: id, title: before.title, color: before.color),
            redo: .editBoard(id: id, title: after.title, color: after.color)
        )
    }

    /// Board `id` deleted; undoing restores it from Recently Deleted.
    static func deleteBoard(id: Int) -> Self {
        Self(
            name: String(localized: "Delete Board", comment: "Undo and redo name: Edit > Undo Delete Board."),
            undo: .deleteBoard(id: id, deleted: false),
            redo: .deleteBoard(id: id, deleted: true)
        )
    }

    /// Label `labelId` added to the card, or removed from it.
    static func label(_ labelId: Int, card: CardReference, added: Bool) -> Self {
        let name = if added {
            String(localized: "Add Label")
        } else {
            String(localized: "Remove Label", comment: "Undo and redo name: Edit > Undo Remove Label.")
        }
        return Self(
            name: name,
            undo: .label(labelId, card: card, added: !added),
            redo: .label(labelId, card: card, added: added)
        )
    }

    /// Participant `userId` (of assignment type `type`) assigned to the card, or unassigned.
    static func assignee(_ userId: String, type: Int, card: CardReference, assigned: Bool) -> Self {
        let name = if assigned {
            String(localized: "Assign Person", comment: "Undo and redo name: Edit > Undo Assign Person.")
        } else {
            String(localized: "Unassign Person", comment: "Undo and redo name: Edit > Undo Unassign Person.")
        }
        return Self(
            name: name,
            undo: .assignee(userId: userId, type: type, card: card, assigned: !assigned),
            redo: .assignee(userId: userId, type: type, card: card, assigned: assigned)
        )
    }
}

// MARK: - Where things are

/// Where a card is: its board, its list, and its position among the list's cards that aren't archived.
struct CardPosition: Equatable, Sendable {
    let boardId: Int
    let stackId: Int
    let index: Int
}

/// A card to change, and where: Deck's card URLs name its board and its list.
struct CardReference: Equatable, Sendable {
    let id: Int
    let boardId: Int
    /// Its list when the change was made. A change is sent to the list the card is in by then, if the board shows
    /// it.
    let stackId: Int

    init(id: Int, boardId: Int, stackId: Int) {
        self.id = id
        self.boardId = boardId
        self.stackId = stackId
    }

    init(_ card: Card, boardId: Int) {
        self.init(id: card.id, boardId: boardId, stackId: card.stackId)
    }
}

/// A board's title and colour, as its edit sheet changes them.
struct BoardLook: Equatable, Sendable {
    let title: String
    let color: String
}
