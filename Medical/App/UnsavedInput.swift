import AppKit
import SwiftUI

extension View {
    /// Marks the sheet this view is in as holding something typed and not yet
    /// saved, so quitting asks before throwing it away (`AppLifecycle`).
    func holdsUnsavedInput(_ isHolding: Bool) -> some View {
        background { UnsavedInputMark(isHolding: isHolding) }
    }
}

/// AppKit already has a place for this fact: the window's own "edited" flag.
/// While it is set, AppKit itself refuses to quit past the sheet.
private struct UnsavedInputMark: NSViewRepresentable {
    let isHolding: Bool

    final class MarkView: NSView {
        var isHolding = false { didSet { mark() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            mark()
        }

        private func mark() {
            window?.isDocumentEdited = isHolding
            window?.preventsApplicationTerminationWhenModal = isHolding
        }
    }

    func makeNSView(context: Context) -> MarkView { MarkView() }
    func updateNSView(_ view: MarkView, context: Context) { view.isHolding = isHolding }
}
