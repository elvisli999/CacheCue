import AppKit
import SwiftUI

/// Says whether the window it sits in can be seen. The menu bar keeps the popover's views
/// alive after it closes, and an animation nobody sees would go on redrawing for days.
struct WindowWatch: NSViewRepresentable {
    @Binding var isSeen: Bool

    func makeNSView(context: Context) -> WatchingView { WatchingView() }

    func updateNSView(_ view: WatchingView, context: Context) {
        view.report = { seen in if isSeen != seen { isSeen = seen } }
    }

    /// An empty view that follows its window's visibility. It tells a moment later: a view may not
    /// change state while it is being laid out.
    final class WatchingView: NSView {
        var report: (Bool) -> Void = { _ in }
        private var observation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Closing the popover takes its window off the screen; the note about occlusion
            // does not come for a window like this one.
            observation = window?.observe(\.isVisible) { [weak self] _, _ in
                DispatchQueue.main.async { self?.tell() }
            }
            DispatchQueue.main.async { [weak self] in self?.tell() }
        }

        private func tell() { report(window?.isVisible ?? false) }
    }
}

/// Stops the motion inside a view while its window is out of sight.
struct StillWhenUnseen: ViewModifier {
    @State private var isSeen = false

    func body(content: Content) -> some View {
        content
            .environment(\.standsStill, !isSeen)
            .background(WindowWatch(isSeen: $isSeen))
    }
}
