import PanelCore
import SwiftUI

@MainActor
private final class FlashHolder: ObservableObject {
    @Published var value: ButtonCircleView.Flash = .none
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
                Image(systemName: button.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: PanelLayout.circleDiameter, height: PanelLayout.circleDiameter)
            .contentShape(Circle())
            .onTapGesture { press() }

            Text(labelText)
                .font(.system(size: 11))
                .foregroundStyle(labelColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: PanelLayout.slotWidth, height: PanelLayout.labelHeight)
        }
        .help(helpText)
        .contextMenu {
            Button("Edit…") { coordinator.showEditor(existing: button, slotIndex: index) }
            Button("Duplicate") { coordinator.duplicate(button) }
            Divider()
            Button("Delete…") { coordinator.confirmDelete(button) }
        }
    }

    private var ringColor: Color {
        switch flash {
        case .none: return Color(hex: button.ringColor)
        case .pressed: return .white
        case .failed: return .red
        }
    }

    private var labelText: String {
        if case .failed(let label, _) = flash { return label }
        return button.name
    }

    private var labelColor: Color {
        if case .failed = flash { return .red }
        return .white
    }

    private var helpText: String {
        if case .failed(_, let detail) = flash { return detail }
        let firstLine = button.prompt.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return "\(button.name)\n\(firstLine)"
    }

    private func press() {
        flash = .pressed
        coordinator.run(button) { outcome in
            switch outcome {
            case .opened:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if flash == .pressed { flash = .none }
                }
            case .failed(let label, let detail):
                let failure = Flash.failed(label: label, detail: detail)
                flash = failure
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if flash == failure { flash = .none }
                }
            }
        }
    }
}
