import Foundation

// MARK: - ErrorContext

/// What the app was doing when something failed (#214), so the message can say which action it was.
///
/// Each case has its own whole sentence in the string catalog, so a translator never has to fit a verb and a noun
/// into someone else's sentence.
enum ErrorContext: Hashable, Sendable, CaseIterable {
    case refreshingBoards
    case creatingBoard
    case savingBoard
    case duplicatingBoard
    case archivingBoard
    case unarchivingBoard
    case deletingBoard
    case restoringBoard

    case creatingList
    case renamingList
    case movingList
    case deletingList

    case creatingCard
    case savingCard
    case movingCard
    case archivingCard
    case unarchivingCard
    case deletingCard
    case markingCardDone
    case tickingChecklistItem
    case loadingArchivedCards
    case assigningCard
    case unassigningCard

    case addingLabelToCard
    case removingLabelFromCard
    case creatingLabel
    case savingLabel
    case deletingLabel

    case sharingBoard
    case changingShare
    case removingShare
    case searchingSharees

    case loadingComments
    case postingComment
    case savingComment
    case deletingComment
    case loadingActivity

    case loadingAttachments
    /// With the file's name.
    case uploadingAttachment(String)
    /// With the attachment's name.
    case downloadingAttachment(String)
    case removingAttachment
    case restoringAttachment

    /// Edit > Undo or Redo (#213), whichever change it was.
    case undoing
    case redoing

    /// Every context, with an example name where one is needed; the tests walk these.
    static let allCases: [Self] = [
        .refreshingBoards, .creatingBoard, .savingBoard, .duplicatingBoard, .archivingBoard, .unarchivingBoard,
        .deletingBoard, .restoringBoard,
        .creatingList, .renamingList, .movingList, .deletingList,
        .creatingCard, .savingCard, .movingCard, .archivingCard, .unarchivingCard, .deletingCard, .markingCardDone,
        .tickingChecklistItem, .loadingArchivedCards, .assigningCard, .unassigningCard,
        .addingLabelToCard, .removingLabelFromCard, .creatingLabel, .savingLabel, .deletingLabel,
        .sharingBoard, .changingShare, .removingShare, .searchingSharees,
        .loadingComments, .postingComment, .savingComment, .deletingComment, .loadingActivity,
        .loadingAttachments, .uploadingAttachment("notes.pdf"), .downloadingAttachment("notes.pdf"),
        .removingAttachment, .restoringAttachment,
        .undoing, .redoing,
    ]

    /// Whether this only reads from the server. A load that fails because the server can't be reached needs no
    /// message of its own: the offline banner says why nothing new is shown.
    var isLoad: Bool {
        switch self {
        case .refreshingBoards, .loadingArchivedCards, .searchingSharees, .loadingComments, .loadingActivity,
             .loadingAttachments:
            true

        default:
            false
        }
    }

    /// What failed, as a sentence: "Couldn't move the card."
    var summary: String {
        boardSummary ?? listSummary ?? cardSummary ?? labelSummary ?? sharingSummary ?? commentSummary
            ?? attachmentSummary ?? undoSummary ?? String(localized: "Something went wrong.")
    }

    private var boardSummary: String? {
        switch self {
        case .refreshingBoards: String(localized: "Couldn't refresh your boards.")
        case .creatingBoard: String(localized: "Couldn't create the board.")
        case .savingBoard: String(localized: "Couldn't save the board.")
        case .duplicatingBoard: String(localized: "Couldn't duplicate the board.")
        case .archivingBoard: String(localized: "Couldn't archive the board.")
        case .unarchivingBoard: String(localized: "Couldn't unarchive the board.")
        case .deletingBoard: String(localized: "Couldn't delete the board.")
        case .restoringBoard: String(localized: "Couldn't restore the board.")
        default: nil
        }
    }

    private var listSummary: String? {
        switch self {
        case .creatingList: String(localized: "Couldn't create the list.")
        case .renamingList: String(localized: "Couldn't rename the list.")
        case .movingList: String(localized: "Couldn't move the list.")
        case .deletingList: String(localized: "Couldn't delete the list.")
        default: nil
        }
    }

    private var cardSummary: String? {
        switch self {
        case .creatingCard: String(localized: "Couldn't create the card.")
        case .savingCard: String(localized: "Couldn't save the card.")
        case .movingCard: String(localized: "Couldn't move the card.")
        case .archivingCard: String(localized: "Couldn't archive the card.")
        case .unarchivingCard: String(localized: "Couldn't unarchive the card.")
        case .deletingCard: String(localized: "Couldn't delete the card.")
        case .markingCardDone: String(localized: "Couldn't change whether the card is done.")
        case .tickingChecklistItem: String(localized: "Couldn't save the checklist item.")
        case .loadingArchivedCards: String(localized: "Couldn't load the archived cards.")
        case .assigningCard: String(localized: "Couldn't assign the card.")
        case .unassigningCard: String(localized: "Couldn't unassign the card.")
        default: nil
        }
    }

    private var labelSummary: String? {
        switch self {
        case .addingLabelToCard: String(localized: "Couldn't add the label to the card.")
        case .removingLabelFromCard: String(localized: "Couldn't remove the label from the card.")
        case .creatingLabel: String(localized: "Couldn't create the label.")
        case .savingLabel: String(localized: "Couldn't save the label.")
        case .deletingLabel: String(localized: "Couldn't delete the label.")
        default: nil
        }
    }

    private var sharingSummary: String? {
        switch self {
        case .sharingBoard: String(localized: "Couldn't share the board.")
        case .changingShare: String(localized: "Couldn't change the sharing permissions.")
        case .removingShare: String(localized: "Couldn't stop sharing the board.")
        case .searchingSharees: String(localized: "Couldn't search for people to share with.")
        default: nil
        }
    }

    private var commentSummary: String? {
        switch self {
        case .loadingComments: String(localized: "Couldn't load the card's comments.")
        case .postingComment: String(localized: "Couldn't post the comment.")
        case .savingComment: String(localized: "Couldn't save the comment.")
        case .deletingComment: String(localized: "Couldn't delete the comment.")
        case .loadingActivity: String(localized: "Couldn't load the card's activity.")
        default: nil
        }
    }

    private var undoSummary: String? {
        switch self {
        case .undoing: String(localized: "Couldn't undo the change.")
        case .redoing: String(localized: "Couldn't redo the change.")
        default: nil
        }
    }

    private var attachmentSummary: String? {
        switch self {
        case .loadingAttachments:
            String(localized: "Couldn't load the card's attachments.")

        case let .uploadingAttachment(name):
            String(localized: "Couldn't upload “\(name)”.", comment: "The file's name is in quotes.")

        case let .downloadingAttachment(name):
            String(localized: "Couldn't download “\(name)”.", comment: "The attachment's name is in quotes.")

        case .removingAttachment:
            String(localized: "Couldn't remove the attachment.")

        case .restoringAttachment:
            String(localized: "Couldn't restore the attachment.")

        default:
            nil
        }
    }
}

// MARK: - FailureReason

/// Why something failed, as a sentence the user can act on (#214). The one place that turns HTTP statuses, network
/// errors and unreadable replies into words; `DeckAPIError.errorDescription` uses it too.
enum FailureReason {
    /// Why `error` happened: "The server had a problem (500). Try again in a moment."
    static func text(for error: Error) -> String {
        if let error = error as? FailureMessage {
            return error.text
        }
        if let error = error as? DeckAPIError {
            return text(for: error)
        }
        if let error = error as? AuthError {
            return text(for: error)
        }
        if let error = error as? URLError {
            return text(for: error)
        }
        if error is DecodingError {
            return unreadableReply
        }
        // The system's own sentence, in the user's language: a file that can't be read or written, and so on.
        return error.localizedDescription
    }

    static func text(for error: DeckAPIError) -> String {
        switch error {
        case .invalidURL:
            String(localized: "The server's address isn't valid. Sign out and sign in again with the right address.")

        case .invalidResponse, .notModified:
            String(localized: "The server sent a reply the app didn't expect. Try again in a moment.")

        case let .badRequest(message):
            String(
                localized: "The server said: “\(message)”",
                comment: "The server's own explanation, often in English, is in quotes."
            )

        case let .undecodable(what, detail):
            unreadableReply(what: what, detail: detail)

        case .unauthorized:
            String(localized: """
            Your Nextcloud session has ended: the app password may have been revoked. Please sign in again.
            """)

        case .permissionDenied:
            String(localized: "You don't have permission to do that. The board's owner can change what you can do.")

        case .maintenance:
            maintenance

        case let .httpStatus(status):
            text(forStatus: status)
        }
    }

    /// Why signing in didn't work (#215), saying what to check.
    static func text(for error: AuthError) -> String {
        switch error {
        case let .cannotReach(server):
            String(localized: "Couldn't reach \(server). Check the address and your connection.")

        case let .needsHTTPS(address):
            String(localized: """
            Shuffleboard needs HTTPS, but the server didn't answer at \(address). Check that it accepts HTTPS \
            connections, or ask its administrator to turn HTTPS on.
            """)

        case let .untrustedCertificate(server):
            String(localized: """
            This Mac doesn't trust the certificate of \(server). Shuffleboard only connects over trusted HTTPS. If \
            the server's certificate comes from your own certificate authority, add that authority in Keychain \
            Access and set it to Always Trust, then try again.
            """)

        case let .certificateOutOfDate(server):
            String(localized: """
            The certificate of \(server) has expired or isn't valid yet. Check that this Mac's date and time are \
            right; if they are, the server's administrator needs to renew the certificate.
            """)

        case let .secureConnectionFailed(server):
            String(localized: """
            A secure connection to \(server) couldn't be made. Shuffleboard only connects over HTTPS, so check \
            that the server accepts HTTPS at this address.
            """)

        case let .network(error):
            text(for: error)

        default:
            serverText(for: error)
        }
    }

    /// Why signing in didn't work, when the server answered.
    private static func serverText(for error: AuthError) -> String {
        switch error {
        case let .notNextcloud(server):
            String(localized: """
            No Nextcloud server was found at this address. If yours is in a sub-folder, include it, for example \
            \(server)/nextcloud.
            """)

        case .notInstalled:
            String(localized: """
            The server at this address hasn't been set up yet. Finish setting it up in a browser, then try again.
            """)

        case .maintenance:
            maintenance

        case let .loginFlowUnavailable(version?):
            String(
                localized: """
                The server (version \(version)) didn't offer the browser sign-in that Shuffleboard uses (Login \
                Flow v2). It may be too old, or a proxy in front of it may be blocking the sign-in.
                """,
                comment: "The server's version number, e.g. 31.0.4."
            )

        case .loginFlowUnavailable(nil):
            String(localized: """
            The server didn't offer the browser sign-in that Shuffleboard uses (Login Flow v2). It may be too \
            old, or a proxy in front of it may be blocking the sign-in.
            """)

        case let .serverStatus(status):
            text(forStatus: status)

        case .unexpectedReply:
            String(localized: """
            The server's answer to the sign-in wasn't what Shuffleboard expected. Check that the address is your \
            Nextcloud server, then try again.
            """)

        case let .refused(message):
            String(
                localized: "The server didn't allow the sign-in. It said: “\(message)”",
                comment: "The server's own explanation, often in English, is in quotes."
            )

        case let .refusedWithStatus(status):
            String(
                localized: "The server didn't allow the sign-in (\(status)). Try signing in again.",
                comment: "The number is the HTTP status, for bug reports."
            )

        case .timedOut:
            String(localized: "Sign-in timed out. Complete sign-in in the browser and try again.")

        case .cannotReach, .needsHTTPS, .untrustedCertificate, .certificateOutOfDate, .secureConnectionFailed,
             .network:
            text(for: error)
        }
    }

    /// The server said it's in maintenance mode, when signing in or for any request after.
    private static var maintenance: String {
        String(localized: "The server is in maintenance mode. Try again later.")
    }

    /// What an HTTP status the server gave without an explanation means.
    static func text(forStatus status: Int) -> String {
        switch status {
        case 403:
            text(for: DeckAPIError.permissionDenied)

        case 404, 410:
            String(localized: "It no longer exists on the server. Refresh to see what's there now.")

        case 409, 412:
            String(localized: "It was changed somewhere else in the meantime. Refresh, then try again.")

        case 413:
            String(localized: "It's larger than the server accepts.")

        case 423:
            String(localized: "It's locked on the server at the moment. Try again in a moment.")

        case 429:
            String(localized: "The server is getting too many requests. Wait a moment, then try again.")

        case 507:
            String(localized: "The server has run out of storage space. Free some space or ask its administrator.")

        case 502, 503, 504:
            String(
                localized: "The server isn't available at the moment (\(status)). It may be down for maintenance.",
                comment: "The number is the HTTP status, for bug reports."
            )

        case 500 ... 599:
            String(
                localized: "The server had a problem (\(status)). Try again in a moment.",
                comment: "The number is the HTTP status, for bug reports."
            )

        default:
            String(
                localized: "The server refused the request (\(status)).",
                comment: "The number is the HTTP status, for bug reports."
            )
        }
    }

    static func text(for error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            String(localized: "This Mac isn't connected to the internet.")

        case .timedOut:
            String(localized: "The server took too long to answer. Try again in a moment.")

        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .networkConnectionLost:
            String(localized: "The server can't be reached. Check your connection and the server's address.")

        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
            String(localized: """
            A secure connection to the server couldn't be made. Its certificate may have expired or may not be \
            trusted by this Mac.
            """)

        case .cannotDecodeContentData, .cannotDecodeRawData, .cannotParseResponse, .badServerResponse,
             .zeroByteResource:
            unreadableReply

        default:
            error.localizedDescription
        }
    }

    private static var unreadableReply: String {
        String(localized: "The server sent a reply the app couldn't read. Try again in a moment.")
    }

    /// `what` and `detail` are developer English ("stacks", "missing key 'id'"), kept for bug reports.
    private static func unreadableReply(what: String, detail: String?) -> String {
        guard let detail else {
            return String(
                localized: "The server sent a reply the app couldn't read (\(what)).",
                comment: "In brackets, in English for bug reports, what was being read, e.g. \"stacks\"."
            )
        }
        return String(
            localized: "The server sent a reply the app couldn't read (\(what): \(detail)).",
            comment: "In brackets, in English for bug reports, what was being read and what was wrong with it."
        )
    }

    /// Whether `error` is a request that was cancelled (its view went away), which is never worth showing.
    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

// MARK: - FailureMessage

/// A failure put into words (#214): what was being done and why it didn't work. Thrown by the `AppState` actions
/// whose sheet shows the error itself, and what a banner is made from.
struct FailureMessage: LocalizedError, Equatable, Sendable {
    /// "Couldn't save the card."
    let summary: String
    /// "You don't have permission to do that…"; nil if there's nothing to add.
    let reason: String?

    init(summary: String, reason: String?) {
        self.summary = summary
        self.reason = reason
    }

    init(_ context: ErrorContext, reason: String? = nil) {
        self.init(summary: context.summary, reason: reason)
    }

    init(_ context: ErrorContext, error: Error) {
        self.init(summary: context.summary, reason: FailureReason.text(for: error))
    }

    /// Both sentences, for where there's one line to show them on.
    var text: String {
        guard let reason else { return summary }
        return String(
            localized: "\(summary) \(reason)",
            comment: "Two sentences: what failed (\"Couldn't save the card.\"), then why."
        )
    }

    var errorDescription: String? {
        text
    }
}
