import AppKit
import Combine
import PanelCore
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

    init(coordinator: PanelCoordinator) {
        self.coordinator = coordinator
        let size = PanelController.size(for: coordinator.model.state)
        panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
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
        panel.alphaValue = Self.restingAlpha

        anchorView.onHoverChange = { [weak self] hovering in
            self?.isHovering = hovering
            self?.updateAlpha()
        }
        // @Published fires on willSet, so hop a turn before reading the new value.
        coordinator.model.$state
            .sink { [weak self] _ in Task { @MainActor in self?.resizeKeepingTopLeft() } }
            .store(in: &cancellables)
        coordinator.$editorOpen
            .sink { [weak self] _ in Task { @MainActor in self?.updateAlpha() } }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.saveTopLeft() }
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

    func moveToDefault() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        panel.setFrameTopLeftPoint(NSPoint(
            x: visible.maxX - panel.frame.width - Self.screenInset,
            y: visible.maxY - Self.screenInset
        ))
        saveTopLeft()
    }

    /// Slot circle in anchorView coordinates (bottom-left origin), for anchoring popovers.
    func anchorRect(forSlot index: Int) -> NSRect {
        let rect = PanelLayout.slotCircleRect(index: index)
        return NSRect(x: rect.minX, y: anchorView.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func resizeKeepingTopLeft() {
        let size = Self.size(for: coordinator.model.state)
        let frame = panel.frame
        guard frame.size != size else { return }
        panel.setFrame(
            NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height),
            display: true,
            animate: true
        )
        panel.invalidateShadow()
    }

    private func restorePosition() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.leftKey) != nil, defaults.object(forKey: Self.topKey) != nil {
            panel.setFrameTopLeftPoint(NSPoint(x: defaults.double(forKey: Self.leftKey), y: defaults.double(forKey: Self.topKey)))
            ensureOnScreen()
        } else {
            moveToDefault()
        }
    }

    private func ensureOnScreen() {
        if !PanelLayout.isUsable(frame: panel.frame, screens: NSScreen.screens.map(\.visibleFrame)) {
            moveToDefault()
        }
    }

    private func saveTopLeft() {
        let defaults = UserDefaults.standard
        defaults.set(Double(panel.frame.minX), forKey: Self.leftKey)
        defaults.set(Double(panel.frame.maxY), forKey: Self.topKey)
    }

    private func updateAlpha() {
        let target: CGFloat = (isHovering || coordinator.editorOpen) ? 1 : Self.restingAlpha
        let panel = self.panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = target
        }
    }
}
