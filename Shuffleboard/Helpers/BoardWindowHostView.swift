import AppKit
import SwiftUI

// MARK: - BoardWindowHostView

/// Finds the window on screen that shows `window`, so quitting can bring forward the window whose card asks about
/// unsaved changes (#249). Put in the window's background; it shows nothing.
struct BoardWindowHostView: NSViewRepresentable {
    let window: BoardWindow

    func makeCoordinator() -> Host {
        Host()
    }

    func makeNSView(context: Context) -> NSView {
        let view = WindowFindingView()
        let host = context.coordinator
        view.onMoveToWindow = { shown in
            host.window = shown
        }
        window.host = host
        return view
    }

    func updateNSView(_: NSView, context: Context) {
        window.host = context.coordinator
    }

    /// The window on screen, as `BoardWindow` sees it.
    @MainActor
    final class Host: BoardWindowHost {
        fileprivate(set) weak var window: NSWindow?

        func bringForward() {
            NSApp.activate()
            window?.makeKeyAndOrderFront(nil)
        }
    }
}

/// Says which window it's in, once it's in one.
private final class WindowFindingView: NSView {
    var onMoveToWindow: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onMoveToWindow?(window)
    }
}
