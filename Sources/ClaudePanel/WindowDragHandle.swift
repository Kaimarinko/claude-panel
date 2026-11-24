import AppKit
import SwiftUI

/// Sits behind the grid. Dragging empty space moves the window; right-clicking shows the panel menu.
struct WindowDragHandle: NSViewRepresentable {
    let makeMenu: () -> NSMenu

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.makeMenu = makeMenu
        return view
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.makeMenu = makeMenu
    }
}

final class DragHandleNSView: NSView {
    var makeMenu: (() -> NSMenu)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        makeMenu?()
    }
}
