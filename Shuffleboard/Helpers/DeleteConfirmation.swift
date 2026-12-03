import Foundation

// MARK: - DeleteConfirmation

/// Wording for delete confirmations, each a whole sentence so it can be translated (#162).
///
/// Deck soft-deletes boards, lists and cards: they can be restored until the server's cleanup job removes them. How
/// long that is depends on the server (Deck's background job, and how often the server runs background jobs), and
/// neither the capabilities nor the documented API say, so the wording doesn't give a time (#222). Boards can be
/// restored from "Recently Deleted" in the sidebar (and deleting one can be undone, #213); lists and cards from Deck in
/// the browser: Deck's documented API can't list or restore deleted lists or cards, only boards and attachments.
enum DeleteConfirmation {
    /// Deleting the card titled `title`.
    static func card(_ title: String) -> String {
        String(
            localized: """
            “\(title)” will be deleted. You can restore it from Deck in your browser for a limited time.
            """,
            comment: "Confirming deleting a card; the card's title is in quotes."
        )
    }

    /// Deleting the card whose sheet is open.
    static var thisCard: String {
        String(
            localized: """
            This card will be deleted. You can restore it from Deck in your browser for a limited time.
            """,
            comment: "Confirming deleting the card that is open."
        )
    }

    /// Deleting the list titled `title`, with its cards.
    static func list(_ title: String) -> String {
        String(
            localized: """
            “\(title)” and all its cards will be deleted. You can restore it from Deck in your browser for a \
            limited time.
            """,
            comment: "Confirming deleting a list; the list's title is in quotes."
        )
    }

    /// Deleting the board titled `title`.
    static func board(_ title: String) -> String {
        String(
            localized: """
            “\(title)” and all its lists and cards will be deleted. You can restore it from Recently Deleted in the \
            sidebar for a limited time.
            """,
            comment: "Confirming deleting a board; the board's title is in quotes. Recently Deleted is in the sidebar."
        )
    }

    /// Signing out of an account (#218): nothing is deleted on the server, but the app forgets the account.
    static var signOut: String {
        String(
            localized: """
            Shuffleboard will forget this account and remove its saved boards from this Mac. Your boards stay on \
            the server.
            """,
            comment: "Confirming signing out of an account; the account's name is in the dialog's title."
        )
    }
}
