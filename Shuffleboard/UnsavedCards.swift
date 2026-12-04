import Foundation

// MARK: - Quitting with unsaved changes (#249)

/// The window on screen that shows a `BoardWindow`, as AppKit has it (`BoardWindowHostView`); kept out of
/// `BoardWindow` so that it needs no AppKit.
///
/// Closing a window needs no such hook: while a card's sheet is on a window, macOS turns off its close button and
/// File > Close (⌘W), as for any sheet, so a window can't be closed with a card open, edited or not.
@MainActor
protocol BoardWindowHost: AnyObject {
    /// Brings the window in front of the others, with the app active.
    func bringForward()
}

// MARK: - QuitReview

/// Quitting while cards have unsaved changes (#249): the card in each window that has them asks in turn ("Discard
/// changes?": Save, Discard or Cancel, or only Discard and Cancel while the server can't be reached), and the app
/// quits once every one has been saved or discarded. Cancel cancels quitting, as does a save that fails or meets a
/// conflict, which the card's sheet then shows; windows not yet asked keep their changes.
///
/// `ShuffleboardApplication` starts one whenever the app is asked to quit: ⌘Q, Log Out, Restart and Shut Down, and
/// Sparkle's Install and Relaunch, which asks the app to quit in the same way.
@MainActor
final class QuitReview {
    /// Whether the app quits now.
    enum Decision: Equatable {
        /// No window has unsaved changes.
        case quitNow
        /// A window with unsaved changes can't ask just now (it's saving, or asking something else); it was brought
        /// forward, and the user finishes that first.
        case cancel
        /// The windows are asking; `reply` gets the answer.
        case wait
    }

    private let app: AppState
    /// The windows still to ask, in order.
    private var waiting: [WeakBoardWindow]
    /// The window asking now.
    private(set) weak var asking: BoardWindow?
    private let reply: @MainActor (Bool) -> Void

    private init(app: AppState, waiting: [BoardWindow], reply: @escaping @MainActor (Bool) -> Void) {
        self.app = app
        self.waiting = waiting.map { WeakBoardWindow(window: $0) }
        self.reply = reply
    }

    /// The windows that don't let the app quit without asking: those whose card has unsaved changes, read-only or
    /// not, in the order given.
    static func windowsBlocking(in windows: [BoardWindow]) -> [BoardWindow] {
        windows.filter(\.openedCardHasUnsavedChanges)
    }

    /// The app was asked to quit: whether it can now, or `windows` (the app's, the one in front first) ask first,
    /// with `reply` told whether to quit once they've been answered.
    static func start(
        in app: AppState,
        windows: [BoardWindow],
        reply: @escaping @MainActor (Bool) -> Void
    )
        -> Decision {
        if let review = app.quitReview {
            // Already asking, and the answer goes to the first request: the window that asks comes forward again.
            review.asking?.host?.bringForward()
            return .wait
        }
        let blocking = windowsBlocking(in: windows)
        guard !blocking.isEmpty else { return .quitNow }
        if let busy = blocking.first(where: { $0.cardEditor?.canAskBeforeLeaving != true }) {
            busy.host?.bringForward()
            return .cancel
        }
        let review = QuitReview(app: app, waiting: blocking, reply: reply)
        app.quitReview = review
        review.askNext()
        return .wait
    }

    /// Asks the next window that still has unsaved changes; quits if none does.
    private func askNext() {
        while !waiting.isEmpty {
            guard let window = waiting.removeFirst().window, window.openedCardHasUnsavedChanges,
                  let editor = window.cardEditor else { continue }
            asking = window
            editor.exitAwaitingAnswer = .quit
            window.host?.bringForward()
            return
        }
        finish(quitting: true)
    }

    /// The answer of `window`'s card: saved or discarded (`quitting`), or cancelled, or not saved after all. An
    /// answer from a window that isn't asking is ignored.
    func answered(by window: BoardWindow, quitting: Bool) {
        guard asking != nil, window === asking else { return }
        asking = nil
        if quitting {
            askNext()
        } else {
            finish(quitting: false)
        }
    }

    private func finish(quitting: Bool) {
        if app.quitReview === self {
            app.quitReview = nil
        }
        reply(quitting)
    }
}
