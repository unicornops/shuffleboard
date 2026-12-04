import AppKit

// MARK: - ShuffleboardApplication

/// The app's `NSApplication` (see `ShuffleboardMain`), for asking before quitting loses a card's unsaved changes
/// (#249).
///
/// Every way of quitting calls `terminate(_:)`: ⌘Q and Shuffleboard > Quit, and the quit Apple event that the Dock's
/// Quit, Log Out, Restart and Shut Down, and Sparkle's Install and Relaunch send. It's the one place that comes before
/// SwiftUI's own check: since macOS 15.4 SwiftUI refuses to quit, without a word, while a sheet that stops quitting
/// is open (`presentationPreventsAppTermination(_:)`), and closes the others before the app delegate is asked, so by
/// then a card's sheet, and the question, would be gone. The card's sheet lets the app quit (see `CardDetailSheet`),
/// and this asks first while it has unsaved changes.
@objc(ShuffleboardApplication)
final class ShuffleboardApplication: NSApplication {
    /// The app's state, set as the app starts.
    static var appState: AppState?

    /// Every card with unsaved changes has been saved or discarded: quitting goes ahead.
    private var isQuittingAfterReview = false

    override func terminate(_ sender: Any?) {
        guard !isQuittingAfterReview, let appState = Self.appState else {
            super.terminate(sender)
            return
        }
        let decision = QuitReview.start(in: appState, windows: frontToBack(appState.windows)) { [weak self] quitting in
            guard quitting else { return }
            // Once the dialog that answered has gone.
            Task { @MainActor [weak self] in
                self?.terminateAfterReview()
            }
        }
        switch decision {
        case .quitNow:
            super.terminate(sender)

        case .cancel, .wait:
            // Not now: the card asks (or is busy), and the app quits once it's answered. To Log Out, or Sparkle's
            // Install and Relaunch, quitting was refused, as when a sheet stops it; Sparkle keeps the update, to
            // install when the app quits.
            break
        }
    }

    private func terminateAfterReview() {
        isQuittingAfterReview = true
        // Returns only if quitting was cancelled after all (another window's sheet stopped it, say).
        super.terminate(nil)
        isQuittingAfterReview = false
    }

    /// `windows` in the order they are on screen, the one in front first, so the window being looked at asks first.
    private func frontToBack(_ windows: [BoardWindow]) -> [BoardWindow] {
        let onScreen = orderedWindows
        func place(_ window: BoardWindow) -> Int {
            guard let shown = (window.host as? BoardWindowHostView.Host)?.window,
                  let index = onScreen.firstIndex(of: shown) else { return onScreen.count }
            return index
        }
        return windows.sorted { place($0) < place($1) }
    }
}
