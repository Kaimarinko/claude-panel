import AppKit
import Combine
import PanelCore
import QuartzCore
import SwiftUI

@MainActor
final class PanelController {
    static let restingAlpha: CGFloat = 0.5
    static let fadeDuration: TimeInterval = 0.2
    static let screenInset: CGFloat = 16
    private static let leftKey = "panelLeft"
    private static let topKey = "panelTop"

    let panel: FloatingPanel
    let anchorView: HoverContainerView
    private let coordinator: PanelCoordinator
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var isHovering = false
    private var isPlacingProgrammatically = false
    /// Demo mode stays fully opaque so screenshots aren't washed out.
    private let restingAlpha: CGFloat

    init(coordinator: PanelCoordinator, capturable: Bool = false) {
        self.coordinator = coordinator
        restingAlpha = capturable ? 1 : Self.restingAlpha
        let size = PanelController.size(for: coordinator.model.state)
        panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size), capturable: capturable)
        anchorView = HoverContainerView(frame: NSRect(origin: .zero, size: size))
        anchorView.wantsLayer = true
        anchorView.layer?.cornerRadius = 22
        anchorView.layer?.masksToBounds = true

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active

        let hosting = NSHostingView(
            rootView: PanelRootView()
                .environmentObject(coordinator)
                .environmentObject(coordinator.model)
                .environmentObject(coordinator.runs)
        )
        hosting.sizingOptions = []

        for view in [effect, hosting] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            anchorView.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: anchorView.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: anchorView.trailingAnchor),
                view.topAnchor.constraint(equalTo: anchorView.topAnchor),
                view.bottomAnchor.constraint(equalTo: anchorView.bottomAnchor),
            ])
        }
        panel.contentView = anchorView
        panel.alphaValue = restingAlpha

        anchorView.onHoverChange = { [weak self] hovering in
            self?.isHovering = hovering
            self?.updateAlpha()
        }
        // stateDidChange fires after the new value is stored (unlike $state's willSet), so the synchronous
        // resize below can't make SwiftUI render the old state and drop the invalidation.
        // Resizing synchronously means the new grid is never drawn into the old-sized window.
        coordinator.model.stateDidChange
            .sink { [weak self] newState in MainActor.assumeIsolated { self?.resizeKeepingTopLeft(for: newState) } }
            .store(in: &cancellables)
        coordinator.$editorOpen
            .sink { [weak self] _ in Task { @MainActor in self?.updateAlpha() } }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            // Synchronous (queue: .main) so the programmatic-placement flag is still set when it fires.
            MainActor.assumeIsolated { self?.saveTopLeft() }
        })
        observers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshHover() }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ensureOnScreen() }
        })

        restorePosition()
        panel.orderFrontRegardless()
    }

    static func size(for state: PanelModel.State) -> CGSize {
        switch state {
        case .ready(let buttons): return PanelLayout.size(buttonCount: buttons.count)
        case .error: return PanelLayout.errorSize
        }
    }

    /// User-initiated reset (menu): place at the default spot and remember it.
    func moveToDefault() {
        placeAtDefault()
        saveTopLeft()
        refreshHover()
    }

    /// Positions without saving (first launch, off-screen fallback).
    private func placeAtDefault() {
        guard let screen = NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        isPlacingProgrammatically = true
        panel.setFrameTopLeftPoint(NSPoint(
            x: visible.maxX - panel.frame.width - Self.screenInset,
            y: visible.maxY - Self.screenInset
        ))
        isPlacingProgrammatically = false
    }

    /// Recompute hover from the real mouse position (tracking areas miss moves during menus, alerts, resizes).
    func refreshHover() {
        isHovering = panel.frame.contains(NSEvent.mouseLocation)
        updateAlpha()
    }

    /// Slot circle in anchorView coordinates (anchorView is flipped: top-left origin).
    func anchorRect(forSlot index: Int) -> NSRect {
        let rect = PanelLayout.slotCircleRect(index: index)
        return NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    private func resizeKeepingTopLeft(for state: PanelModel.State) {
        let size = Self.size(for: state)
        let frame = panel.frame
        guard frame.size != size else { return }
        let newFrame = NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        isPlacingProgrammatically = true
        // No implicit Core Animation on the layer-backed container, effect view or hosting layer while resizing.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrame(newFrame, display: false, animate: false)
            anchorView.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            CATransaction.commit()
        }
        isPlacingProgrammatically = false
        DispatchQueue.main.async { [weak self] in
            self?.panel.invalidateShadow()
            self?.refreshHover()
        }
    }

    private func restorePosition() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.leftKey) != nil, defaults.object(forKey: Self.topKey) != nil {
            isPlacingProgrammatically = true
            panel.setFrameTopLeftPoint(NSPoint(x: defaults.double(forKey: Self.leftKey), y: defaults.double(forKey: Self.topKey)))
            isPlacingProgrammatically = false
            ensureOnScreen()
        } else {
            placeAtDefault()
        }
    }

    private func ensureOnScreen() {
        if !PanelLayout.isUsable(frame: panel.frame, screens: NSScreen.screens.map(\.visibleFrame)) {
            placeAtDefault()
        }
    }

    private func saveTopLeft() {
        guard !isPlacingProgrammatically else { return }
        let defaults = UserDefaults.standard
        defaults.set(Double(panel.frame.minX), forKey: Self.leftKey)
        defaults.set(Double(panel.frame.maxY), forKey: Self.topKey)
    }

    private func updateAlpha() {
        let target: CGFloat = (isHovering || coordinator.editorOpen) ? 1 : restingAlpha
        let panel = self.panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = target
        }
    }
}
