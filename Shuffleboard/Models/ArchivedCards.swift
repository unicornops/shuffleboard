import Combine
import Foundation

// MARK: - ArchivedCardsModel

/// What the archived-cards sheet shows: a board's archived cards by list, or why they couldn't be loaded (#214),
/// which the sheet shows in their place with a Try Again button.
@MainActor
final class ArchivedCardsModel: ObservableObject {
    enum State {
        case loading
        /// The board's lists in board order; those without archived cards are left out when shown.
        case loaded([Stack])
        /// Why loading failed, as a sentence.
        case failed(String)
    }

    @Published private(set) var state = State.loading
    /// The cards being unarchived, by id, whose buttons are off meanwhile.
    @Published private(set) var unarchiving: Set<Int> = []

    /// The lists that have archived cards.
    var stacksWithArchivedCards: [Stack] {
        guard case let .loaded(stacks) = state else { return [] }
        return stacks.filter { !$0.archivedCards.isEmpty }
    }

    /// Loads the board's archived cards: at first, and again from Try Again.
    func load(boardId: Int, from appState: AppState) async {
        state = .loading
        do {
            state = try await .loaded(appState.archivedStacks(boardId: boardId))
        } catch let failure as FailureMessage {
            // The sheet's title says what couldn't be loaded; this is why.
            state = .failed(failure.reason ?? failure.summary)
        } catch {
            state = .failed(FailureReason.text(for: error))
        }
    }

    /// Unarchives `card` and takes it off the sheet; a failure goes to the banner and the card stays. It goes on
    /// `window`'s undo list (#213).
    func unarchive(_ card: Card, boardId: Int, in window: BoardWindow) async {
        unarchiving.insert(card.id)
        defer { unarchiving.remove(card.id) }
        guard await window.unarchive(card, boardId: boardId), case let .loaded(current) = state else { return }
        // Drop it from this sheet; the board's lists were reloaded with the card back in place.
        state = .loaded(current.map { stack in
            var stack = stack
            stack.cards = stack.cards?.filter { $0.id != card.id }
            return stack
        })
    }
}
