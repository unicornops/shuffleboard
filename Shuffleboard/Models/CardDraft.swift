import Combine
import Foundation

// MARK: - CardEdits

/// What the card sheet edits and saves with Save: the card's own fields. Labels, assignees, attachments and comments
/// are changed straight away, each with its own request.
struct CardEdits: Equatable {
    var title: String
    var description: String
    /// nil removes the start date.
    var startDate: Date?
    /// nil removes the due date.
    var dueDate: Date?
    var isDone: Bool

    /// Deck accepts a start date after the due date, so the app checks it.
    var datesAreInOrder: Bool {
        guard let startDate, let dueDate else { return true }
        return startDate <= dueDate
    }

    static var datesOutOfOrderMessage: String {
        String(localized: "The start date is after the due date.")
    }
}

/// One of `CardEdits`' fields.
enum CardField: CaseIterable, Hashable, Sendable {
    case title, description, startDate, dueDate, done
}

extension CardEdits {
    /// The card's fields as the server sent them.
    init(card: Card) {
        self.init(
            title: card.title,
            description: card.description ?? "",
            startDate: card.startDate,
            dueDate: card.dueDate,
            isDone: card.isDone
        )
    }

    /// Whether `field` has another value in `other`. Dates are compared as Deck keeps them, to the second.
    func differs(from other: CardEdits, in field: CardField) -> Bool {
        switch field {
        case .title: title != other.title
        case .description: description != other.description
        case .startDate: Self.deckString(startDate) != Self.deckString(other.startDate)
        case .dueDate: Self.deckString(dueDate) != Self.deckString(other.dueDate)
        case .done: isDone != other.isDone
        }
    }

    /// Sets `field` to its value in `other`.
    mutating func take(_ field: CardField, from other: CardEdits) {
        switch field {
        case .title: title = other.title
        case .description: description = other.description
        case .startDate: startDate = other.startDate
        case .dueDate: dueDate = other.dueDate
        case .done: isDone = other.isDone
        }
    }

    private static func deckString(_ date: Date?) -> String? {
        date.map(DeckDate.string(from:))
    }
}

// MARK: - CardDraft

/// The card sheet's unsaved changes (#211): the fields as the sheet shows them, and as the server had them when the
/// sheet opened (or last caught up with it), which says which fields the user changed.
///
/// Deck replaces every field of a card on an update, and doesn't check whether the card changed since it was read,
/// so saving starts from the card as the server has it now and sends only the fields the user changed
/// (`merged(onto:now:)`). A field the user changed that was also changed on the server is a conflict, which the
/// user settles before anything is sent (`conflicts(with:)`).
struct CardDraft {
    /// The fields as the server had them, as far as the sheet knows.
    private(set) var base: CardEdits
    /// The fields as the sheet shows them.
    var fields: CardEdits

    init(card: Card) {
        self.base = CardEdits(card: card)
        self.fields = base
    }

    /// A draft that changes `base` to `fields`, as undo and redo send it (#213).
    init(base: CardEdits, fields: CardEdits) {
        self.base = base
        self.fields = fields
    }

    /// The fields the user changed.
    var changedFields: [CardField] {
        CardField.allCases.filter { fields.differs(from: base, in: $0) }
    }

    var hasChanges: Bool {
        !changedFields.isEmpty
    }

    /// The card changed on the server: the fields the user hasn't changed take the server's values, so the sheet
    /// shows them. A field the user changed keeps their value, and is no longer a change if the server now has it
    /// too.
    mutating func catchUp(with server: CardEdits) {
        for field in CardField.allCases {
            let untouched = !fields.differs(from: base, in: field)
            let agreed = !fields.differs(from: server, in: field)
            if untouched || agreed {
                fields.take(field, from: server)
                base.take(field, from: server)
            }
        }
    }

    /// The fields the user changed that were changed on the server too, to something else, since the sheet last
    /// caught up with it.
    func conflicts(with server: CardEdits) -> [CardField] {
        changedFields.filter { server.differs(from: base, in: $0) && server.differs(from: fields, in: $0) }
    }

    /// Settles a conflict by keeping the user's values of `conflicting`: the server's become the base, so saving
    /// sends the user's over them.
    mutating func keepMine(over server: CardEdits, in conflicting: [CardField]) {
        for field in conflicting {
            base.take(field, from: server)
        }
    }

    /// Settles a conflict by taking the server's values of `conflicting`, which are then no longer changes.
    mutating func takeTheirs(from server: CardEdits, in conflicting: [CardField]) {
        for field in conflicting {
            fields.take(field, from: server)
            base.take(field, from: server)
        }
    }

    /// Notes that the server has `value` for `field` and the sheet shows it, as after a checklist item was ticked
    /// and saved straight away.
    mutating func setSaved(_ field: CardField, from value: CardEdits) {
        fields.take(field, from: value)
        base.take(field, from: value)
    }

    /// Notes that the server still has `value` for `field`, after the sheet took a change to it as saved and saving
    /// it failed: the change becomes one the user can still save or discard.
    mutating func setBase(_ field: CardField, from value: CardEdits) {
        base.take(field, from: value)
    }

    /// The card to send: the server's copy `server` with the fields the user changed. Marking a card done stamps it
    /// with `now`, unless the server has it done already.
    func merged(onto server: Card, now: Date) -> Card {
        var card = server
        for field in changedFields {
            switch field {
            case .title:
                card.title = fields.title

            case .description:
                card.description = fields.description

            case .startDate:
                card.startdate = fields.startDate.map(DeckDate.string(from:))

            case .dueDate:
                card.duedate = fields.dueDate.map(DeckDate.string(from:))

            case .done:
                if !fields.isDone {
                    card.done = nil
                } else if !server.isDone {
                    card.done = DeckDate.string(from: now)
                }
            }
        }
        return card
    }
}

// MARK: - CardConflict

/// Saving found that fields the user changed in the card sheet were changed on the server too (#211). Nothing was
/// sent; the sheet asks which to keep.
struct CardConflict: Error, Identifiable {
    /// The card as the server has it.
    let server: Card
    /// The fields changed both in the sheet and on the server, in `CardField` order.
    let fields: [CardField]

    var id: Int {
        server.id
    }

    /// The server's values.
    var serverFields: CardEdits {
        CardEdits(card: server)
    }
}

// MARK: - CardSheetExit

/// Ways to leave the card sheet, which ask first while it has unsaved changes (#211).
enum CardSheetExit: Equatable {
    /// Close (or Cancel, or Escape), or Save once the card is saved.
    case close
    /// Archive Card.
    case archive
    /// Another card, or another board, is being opened in the window (from a notification, a shortcut or a link);
    /// see `BoardWindow.cardWaitingToOpen`.
    case openOther
    /// The app is quitting (#249); see `QuitReview`.
    case quit
}

// MARK: - CardEditor

/// What the card sheet edits, and saving it (#211). The sheet holds one for as long as it's open; the window keeps
/// a weak reference (`BoardWindow.cardEditor`) to know whether opening something else would lose changes.
@MainActor
final class CardEditor: ObservableObject {
    let cardId: Int
    let boardId: Int
    /// The card's list, as the server last said.
    private(set) var stackId: Int

    @Published var draft: CardDraft
    /// The comment being written, which counts as an unsaved change too.
    @Published var commentDraft = ""
    /// The comment field has the keyboard focus, so Command-Return posts the comment rather than saving the card.
    @Published var isComposingComment = false
    @Published private(set) var isSaving = false
    /// Why the card couldn't be saved, shown beside Save.
    @Published var saveError: String?
    /// Fields changed both here and on the server, found by Save; the sheet asks which to keep.
    @Published var conflict: CardConflict?
    /// A way out of the sheet that waits for the user to say what to do with the unsaved changes.
    @Published var exitAwaitingAnswer: CardSheetExit?
    /// What Save goes on to do once the card is saved, kept while a conflict is settled.
    private(set) var exitAfterSave = CardSheetExit.close
    /// The dates the pickers show while the card has none, kept when a date is turned off and on again.
    @Published private(set) var startDatePick: Date
    @Published private(set) var dueDatePick: Date
    /// When the server last changed the card, of the copies the sheet has seen; an older copy is ignored.
    private var lastModified: Int?
    /// The window the sheet is in, whose undo list a save goes on (#213). Set by the sheet.
    weak var window: BoardWindow?
    /// The sheet is showing something of its own (a confirmation, the New Label sheet, the file picker), so it can't
    /// ask about quitting just now (#249). Set by the sheet.
    var isShowingOtherPresentation = false
    /// The checklist items being saved, one after another.
    private var ticks: Task<Void, Never>?

    init(card: Card, boardId: Int, now: Date = Date()) {
        self.cardId = card.id
        self.boardId = boardId
        self.stackId = card.stackId
        self.draft = CardDraft(card: card)
        self.startDatePick = card.startDate ?? Self.defaultStartDate(now: now)
        self.dueDatePick = card.dueDate ?? Self.defaultDueDate(now: now)
        self.lastModified = card.lastModified
    }

    // MARK: State

    /// The comment being written, if there's one that isn't blank.
    var unpostedComment: String? {
        let trimmed = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Whether closing the sheet now would lose something: a changed field or a comment not yet posted.
    var hasUnsavedChanges: Bool {
        draft.hasChanges || unpostedComment != nil
    }

    /// Whether Save can be pressed (the server must be reachable as well).
    var canSave: Bool {
        !isSaving && !draft.fields.title.isEmpty && draft.fields.datesAreInOrder
    }

    /// Whether "Discard changes?" offers Save as well as Discard and Cancel: not while the server can't be reached
    /// (`readOnly`), nor while the card couldn't be saved as it is.
    func offersSave(readOnly: Bool) -> Bool {
        !readOnly && canSave
    }

    /// Whether the sheet can ask "Discard changes?" now, for quitting (#249): not while it's saving, asking already,
    /// or showing something else, which the user finishes first.
    var canAskBeforeLeaving: Bool {
        !isSaving && conflict == nil && exitAwaitingAnswer == nil && !isShowingOtherPresentation
    }

    // MARK: Dates

    var hasStartDate: Bool {
        get { draft.fields.startDate != nil }
        set { draft.fields.startDate = newValue ? startDatePick : nil }
    }

    var startDate: Date {
        get { draft.fields.startDate ?? startDatePick }
        set {
            startDatePick = newValue
            if hasStartDate {
                draft.fields.startDate = newValue
            }
        }
    }

    var hasDueDate: Bool {
        get { draft.fields.dueDate != nil }
        set { draft.fields.dueDate = newValue ? dueDatePick : nil }
    }

    var dueDate: Date {
        get { draft.fields.dueDate ?? dueDatePick }
        set {
            dueDatePick = newValue
            if hasDueDate {
                draft.fields.dueDate = newValue
            }
        }
    }

    /// Today at 9:00, the starting point when adding a start date.
    static func defaultStartDate(now: Date = Date()) -> Date {
        Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? now
    }

    /// Tomorrow at 9:00, the starting point when adding a due date.
    static func defaultDueDate(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    // MARK: Keeping up with the server

    /// The card as the server has it (from a refresh of the board, or read for the sheet): the fields the user hasn't
    /// changed show its values. A copy older than one already seen is ignored.
    func catchUp(with card: Card) {
        guard card.id == cardId else { return }
        if let modified = card.lastModified {
            if let known = lastModified, modified < known {
                return
            }
            lastModified = modified
        }
        if card.stackId != 0 {
            stackId = card.stackId
        }
        draft.catchUp(with: CardEdits(card: card))
        if let start = card.startDate, !draft.changedFields.contains(.startDate) {
            startDatePick = start
        }
        if let due = card.dueDate, !draft.changedFields.contains(.dueDate) {
            dueDatePick = due
        }
    }

    // MARK: Saving

    /// Saves the changed fields, then posts the comment being written, so Save never leaves anything behind. Returns
    /// whether it all went through, after which the sheet does `exit`. On a conflict it returns false and sets
    /// `conflict`; once that's settled (`settleConflict`), the sheet saves again and goes on with `exitAfterSave`.
    ///
    /// Saving for quitting (`.quit`) that doesn't go through cancels quitting (#249): the app stays open, showing why
    /// or asking which version to keep, and once that's settled Save only saves.
    func save(with appState: AppState, then exit: CardSheetExit = .close) async -> Bool {
        let saved = await saveAll(with: appState, then: exit)
        if !saved, exit == .quit {
            exitAfterSave = .close
            if let window {
                window.app.quitReview?.answered(by: window, quitting: false)
            }
        }
        return saved
    }

    private func saveAll(with appState: AppState, then exit: CardSheetExit) async -> Bool {
        exitAfterSave = exit
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        // A checklist item still being saved goes first, so this starts from what it saved.
        await ticks?.value
        do {
            let sent = draft
            let saved = try await appState.saveCard(sent, cardId: cardId, boardId: boardId, stackId: stackId)
            lastModified = saved.lastModified ?? lastModified
            if saved.stackId != 0 {
                stackId = saved.stackId
            }
            draft = CardDraft(card: saved)
            recordUndo(of: sent, saved: saved)
        } catch let found as CardConflict {
            conflict = found
            return false
        } catch {
            saveError = error.localizedDescription
            return false
        }
        guard let comment = unpostedComment else { return true }
        guard CardComment.isPostable(comment) else {
            saveError = FailureMessage(.postingComment, reason: Self.commentTooLongMessage).text
            return false
        }
        // A failure goes to the banner, and the comment stays to try again.
        guard await appState.addComment(comment, toCardId: cardId) != nil else { return false }
        commentDraft = ""
        return true
    }

    /// Puts a save on the window's undo list (#213): undoing it puts back the fields the user changed, as they were
    /// before.
    private func recordUndo(of sent: CardDraft, saved: Card) {
        let after = CardEdits(card: saved)
        var before = after
        for field in sent.changedFields {
            before.take(field, from: sent.base)
        }
        window?.cardWasSaved(cardId: cardId, boardId: boardId, stackId: stackId, before: before, after: after)
    }

    static var commentTooLongMessage: String {
        String(localized: "A comment can be up to \(CardComment.maximumLength) characters long.")
    }

    /// The user's answer to `conflict`: keep their values, or take the server's. Either way the sheet saves again.
    func settleConflict(keepingMine: Bool) {
        guard let conflict else { return }
        if keepingMine {
            draft.keepMine(over: conflict.serverFields, in: conflict.fields)
        } else {
            draft.takeTheirs(from: conflict.serverFields, in: conflict.fields)
        }
        self.conflict = nil
    }

    // MARK: Checklists

    /// Ticks or unticks the checklist item on `line` of the description. It's saved straight away, as in Deck's
    /// web page, unless the description has unsaved changes, or the server can't be reached: then it's a change
    /// like any other, saved with Save.
    func toggleTask(atLine line: Int, with appState: AppState) {
        let shown = draft.fields.description
        let toggled = Markdown.togglingTask(atLine: line, in: shown)
        guard toggled != shown else { return }
        guard !draft.changedFields.contains(.description), !appState.isReadOnly else {
            draft.fields.description = toggled
            return
        }
        // Shown straight away.
        var value = draft.fields
        value.description = toggled
        draft.setSaved(.description, from: value)
        let previous = ticks
        // Holds on to the editor, so a tick is saved even if the sheet closes meanwhile.
        ticks = Task {
            await previous?.value
            await self.saveTick(atLine: line, shown: shown, toggled: toggled, with: appState)
        }
    }

    private func saveTick(atLine line: Int, shown: String, toggled: String, with appState: AppState) async {
        let result = await appState.toggleTask(
            atLine: line,
            shownAs: shown,
            cardId: cardId,
            boardId: boardId,
            stackId: stackId
        )
        switch result {
        case let .saved(card):
            catchUp(with: card)

        case let .changedElsewhere(card):
            // The tick is dropped (the banner says so) and the server's description shown, unless the user has
            // started changing it meanwhile.
            if draft.fields.description == toggled {
                draft.setSaved(.description, from: CardEdits(card: card))
            }
            catchUp(with: card)

        case nil:
            // Not saved (the banner says why): the tick stays, as a change to save with the card or discard.
            if draft.base.description == toggled {
                var value = draft.base
                value.description = shown
                draft.setBase(.description, from: value)
            }
        }
    }
}
