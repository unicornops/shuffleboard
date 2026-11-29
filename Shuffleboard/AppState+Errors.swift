import Foundation
import os

private let errorLogger = Logger(subsystem: "ie.unicornops.shuffleboard", category: "Errors")

// MARK: - Reporting errors (#214)

/// Where a failure is shown depends on where the user is looking:
///
/// - An action with no UI of its own (moving a card, deleting a list, a change made in a sheet that stays open…)
///   calls `report(_:while:retry:)`, which shows a banner saying what failed and why.
/// - An action whose sheet is waiting for it (the create sheets, the card sheet's Save, the archived cards) throws a
///   `FailureMessage` made by `failure(_:while:)`, and the sheet shows it beside its own buttons.
/// - `errorMessage` is only for signing in and for the board list that couldn't be loaded at all.
///
/// A failure that means the server can't be reached also turns the app read-only (`noteConnectionProblem`), and the
/// offline banner explains that once, so such failures never pile up as banners of their own.
@MainActor
extension AppState {
    /// Shows a banner saying that `context` failed and why. With `retry`, the banner offers Try Again, which calls
    /// it: pass one only where doing the same thing twice is harmless.
    ///
    /// Shows nothing for a cancelled request, or for an ended session (which signs out and says so). If the server
    /// can't be reached, a load shows nothing more than the offline banner, and an action leaves a passing note, so
    /// it's clear it wasn't done.
    func report(_ error: Error, while context: ErrorContext, retry: (@MainActor () async -> Void)? = nil) {
        guard !FailureReason.isCancellation(error), !endSessionIfUnauthorized(error) else { return }
        let message = FailureMessage(context, error: error)
        if noteConnectionProblem(error) {
            if !context.isLoad {
                showBanner(.information, title: message.summary, detail: message.reason)
            }
            return
        }
        showBanner(.failure, title: message.summary, detail: message.reason, retry: retry)
    }

    /// What a sheet should show for `error`, which stopped `context`. Like `report`, an ended session signs out and
    /// an unreachable server turns the app read-only; the message goes to the sheet rather than a banner.
    func failure(_ error: Error, while context: ErrorContext) -> FailureMessage {
        if !endSessionIfUnauthorized(error) {
            noteConnectionProblem(error)
        }
        return FailureMessage(context, error: error)
    }

    /// Adds a banner and reads it out to VoiceOver. An informational one goes away by itself.
    func showBanner(
        _ kind: Banner.Kind,
        title: String,
        detail: String? = nil,
        retry: (@MainActor () async -> Void)? = nil
    ) {
        let banner = banners.add(kind, title: title, detail: detail, retry: retry)
        announce(banner.text)
        guard kind == .information else { return }
        let lifetime = informationBannerLifetime
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(lifetime))
            self?.dismissBanner(banner.id)
        }
    }

    func dismissBanner(_ id: Banner.ID) {
        banners.dismiss(id)
    }

    func dismissAllBanners() {
        banners.dismissAll()
    }

    /// The banner's Try Again: takes the banner away and does again what failed. A second failure shows a new one.
    func retry(_ banner: Banner) async {
        banners.dismiss(banner.id)
        await banner.retry?()
    }

    /// The newest banner's text; nil when there are none.
    var actionError: String? {
        banners.newest?.text
    }

    /// Logs that the Keychain couldn't be updated: the kind of error only, never an account or a credential.
    func logKeychainFailure(_ error: Error) {
        let error = error as NSError
        errorLogger.error("Saving accounts to the Keychain failed: \(error.domain, privacy: .public) \(error.code)")
    }

    /// Logs a failed Keychain update while signing out of `accountId`, and returns what to tell the user: the
    /// account is gone from the app, but would be back the next time it opens.
    func keychainFailureMessage(_ error: Error, signingOutOf accountId: Account.ID) -> String {
        logKeychainFailure(error)
        return String(localized: """
        \(accountId) was signed out, but the Keychain couldn't be updated, so the account may be back the next \
        time Shuffleboard opens. If it is, sign out of it again.
        """)
    }

    // MARK: - Files that weren't attached

    /// The file chooser itself failed, so nothing was uploaded.
    func reportFilesNotChosen(_ error: Error) {
        guard !FailureReason.isCancellation(error) else { return }
        showBanner(
            .failure,
            title: String(localized: "Couldn't open the files you chose."),
            detail: FailureReason.text(for: error)
        )
    }

    /// Files chosen for a card that macOS wouldn't let the app read, by name; they were skipped.
    func reportUnreadableFiles(_ names: [String]) {
        guard !names.isEmpty else { return }
        showBanner(
            .failure,
            title: Self.notAttachedMessage(names),
            detail: String(localized: "macOS didn't let Shuffleboard read what you chose. Try Add File\u{2026} again.")
        )
    }

    /// Folders chosen for a card, by name; Deck attaches files only, so they were skipped.
    func reportSkippedFolders(_ names: [String]) {
        guard !names.isEmpty else { return }
        showBanner(
            .failure,
            title: Self.notAttachedMessage(names),
            detail: String(
                localized: "A folder can't be attached to a card. Compress it first, then attach the archive."
            )
        )
    }

    /// "“a.pdf” and “b.pdf” weren't attached."
    nonisolated static func notAttachedMessage(_ names: [String]) -> String {
        let quoted = names.map { String(localized: "“\($0)”", comment: "A file's name in quotes, in a list of them.") }
        let list = quoted.formatted(.list(type: .and))
        return String(
            localized: "\(names.count) files weren't attached: \(list)",
            comment: "The list is the files' names, each in quotes. Plural by the count, which isn't shown."
        )
    }
}
