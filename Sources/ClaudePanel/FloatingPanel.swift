import AppKit

final class FloatingPanel: NSPanel {
    /// `capturable` is true only in demo mode (`--demo`), so README screenshots can see the panel.
    init(contentRect: NSRect, capturable: Bool = false) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        // All Spaces, not over full-screen apps (no .fullScreenAuxiliary).
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Moving is handled explicitly by WindowDragHandle so button drags can reorder.
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
        // Best effort: newer macOS may ignore this for ScreenCaptureKit (Zoom/Meet). Best effort; see README 'Verified behaviour'.
        sharingType = capturable ? .readOnly : .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
