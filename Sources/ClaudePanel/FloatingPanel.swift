import AppKit

/// TEMP instrumentation: NSLog plus an append-only file, in case unified logging redacts or drops lines.
func cpFrameLog(_ message: String) {
    NSLog("%@", message)
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ClaudePanel-frames.log")
    let line = "\(Date()) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        try? handle.close()
    } else {
        try? line.write(to: url, atomically: false, encoding: .utf8)
    }
}

final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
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
        // Best effort: newer macOS may ignore this for ScreenCaptureKit (Zoom/Meet). Verified in Task 9.
        sharingType = .none
        // TEMP instrumentation
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                cpFrameLog("[CPFRAME] didResize frame=\(NSStringFromRect(self?.frame ?? .zero))")
            }
        }
    }

    // TEMP instrumentation: who changes the frame?
    private func logFrame(_ method: String, _ new: String) {
        let stack = Thread.callStackSymbols.prefix(15).joined(separator: "\n")
        cpFrameLog("[CPFRAME] \(method) old=\(NSStringFromRect(frame)) new=\(new)\n\(stack)")
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        logFrame("setFrame(display:)", NSStringFromRect(frameRect))
        super.setFrame(frameRect, display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        logFrame("setFrame(display:animate:\(animateFlag))", NSStringFromRect(frameRect))
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
    }

    override func setFrameOrigin(_ point: NSPoint) {
        logFrame("setFrameOrigin", NSStringFromPoint(point))
        super.setFrameOrigin(point)
    }

    override func setContentSize(_ size: NSSize) {
        logFrame("setContentSize", NSStringFromSize(size))
        super.setContentSize(size)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
