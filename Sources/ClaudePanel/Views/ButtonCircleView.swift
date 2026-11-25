import AppKit
import PanelCore
import SwiftUI

@MainActor
private final class FlashHolder: ObservableObject {
    @Published var value: ButtonCircleView.Flash = .none
    /// Bumped on every press/failure so a stale reset can't clear a newer state.
    var generation = 0
}

struct ButtonCircleView: View {
    enum Flash: Equatable {
        case none
        case pressed
        case failed(label: String, detail: String)
    }

    let button: PanelButton
    let index: Int
    @EnvironmentObject private var coordinator: PanelCoordinator
    @EnvironmentObject private var runs: RunRegistry
    private var run: RunRegistry.Status { runs.status(for: button.id) }
    // @StateObject rather than @State: the @State macro's plugin ships only with Xcode.
    @StateObject private var flashHolder = FlashHolder()

    private var flash: Flash {
        get { flashHolder.value }
        nonmutating set { flashHolder.value = newValue }
    }

    var body: some View {
        VStack(spacing: PanelLayout.labelGap) {
            ZStack {
                Circle().fill(Color.black.opacity(0.25))
                Circle().strokeBorder(ringColor, lineWidth: 4)
                Image(systemName: iconName)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                if run.running {
                    SpinningArc().allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge = badgeSymbol {
                    Image(systemName: badge)
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Color.black.opacity(0.85)))
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if run.unread && !run.running {
                    Circle()
                        .fill(Color(nsColor: .systemBlue))
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: PanelLayout.circleDiameter, height: PanelLayout.circleDiameter)
            .contentShape(Circle())
            .onTapGesture { press() }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(button.name)
            .accessibilityHint(modeHint)
            .accessibilityAction { press() }

            Text(labelText)
                .font(.system(size: 11))
                .foregroundStyle(labelColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: PanelLayout.slotWidth, height: PanelLayout.labelHeight)
                .accessibilityHidden(true)
        }
        .help(helpText)
        .contextMenu {
            Button("Edit…") { coordinator.showEditor(existing: button, slotIndex: index) }
            Button("Duplicate") { coordinator.duplicate(button) }
            if run.running {
                Button("Stop run") { runs.stop(button.id) }
            }
            if run.lastSessionId != nil {
                Button("Open last result") { runs.openLastResult(button.id) }
            }
            Divider()
            Button("Delete…") { coordinator.confirmDelete(button) }
        }
    }

    private var ringColor: Color {
        switch flash {
        case .pressed: return .white
        case .failed: return .red
        case .none: return run.failure != nil ? .red : Color(hex: button.ringColor)
        }
    }

    private var labelText: String {
        if case .failed(let label, _) = flash { return label }
        if run.failure != nil { return "Run failed" }
        if run.running { return "Running…" }
        return button.name
    }

    private var labelColor: Color {
        if case .failed = flash { return .red }
        return run.failure != nil ? .red : .white
    }

    private var badgeSymbol: String? {
        if button.willAutoSend { return "paperplane.fill" }
        if button.runsInBackground { return "moon.fill" }
        return nil
    }

    private var modeHint: String {
        if button.willAutoSend { return "Sends automatically" }
        if button.runsInBackground { return run.running ? "Running in the background" : "Runs in the background" }
        return ""
    }

    private var helpText: String {
        if case .failed(_, let detail) = flash { return detail }
        if let failure = run.failure { return failure }
        let firstLine = button.prompt.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let suffix = modeHint.isEmpty ? "" : "\n" + modeHint
        return "\(button.name)\n\(firstLine)\(suffix)"
    }

    private var iconName: String {
        NSImage(systemSymbolName: button.icon, accessibilityDescription: nil) == nil ? "play.fill" : button.icon
    }

    private func press() {
        let holder = flashHolder
        holder.generation += 1
        let pressGeneration = holder.generation
        holder.value = .pressed
        coordinator.run(button) { outcome in
            switch outcome {
            case .opened:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if holder.generation == pressGeneration, holder.value == .pressed { holder.value = .none }
                }
            case .failed(let label, let detail):
                holder.generation += 1
                let failureGeneration = holder.generation
                holder.value = .failed(label: label, detail: detail)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if holder.generation == failureGeneration { holder.value = .none }
                }
            }
        }
    }
}

/// A white arc spinning over the ring while a background run is going. TimelineView drives it,
/// because SwiftUI's @State macro (needed for a repeatForever animation) isn't available without Xcode.
private struct SpinningArc: View {
    var body: some View {
        TimelineView(.animation) { context in
            let period = 1.2
            let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 360
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(angle))
                .padding(2) // centres the stroke on the 4pt ring drawn with strokeBorder
        }
    }
}
