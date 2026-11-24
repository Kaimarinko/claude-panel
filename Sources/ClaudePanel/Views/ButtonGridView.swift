import PanelCore
import SwiftUI

@MainActor
private final class DropState: ObservableObject {
    /// Index of the slot whose left edge shows the insertion bar (buttons.count = the plus slot).
    @Published var target: Int?
}

struct ButtonGridView: View {
    let buttons: [PanelButton]
    @EnvironmentObject private var coordinator: PanelCoordinator
    // @StateObject rather than @State: the @State macro's plugin ships only with Xcode.
    @StateObject private var drop = DropState()

    private static let gapHitInset: CGFloat = PanelLayout.columnSpacing
    private static let payloadPrefix = "claude-panel-button:"

    private let columns = Array(
        repeating: GridItem(.fixed(PanelLayout.slotWidth), spacing: PanelLayout.columnSpacing),
        count: PanelLayout.columns
    )

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: PanelLayout.rowSpacing) {
            ForEach(Array(buttons.enumerated()), id: \.element.id) { index, button in
                dropTarget(
                    ButtonCircleView(button: button, index: index)
                        .draggable("\(Self.payloadPrefix)\(button.id.uuidString)"),
                    insertBefore: index
                )
            }
            dropTarget(PlusSlotView(index: buttons.count), insertBefore: buttons.count)
        }
        .frame(width: PanelLayout.gridWidth, alignment: .leading)
    }

    private func dropTarget<V: View>(_ content: V, insertBefore slot: Int) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if drop.target == slot {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.accentColor)
                        .frame(width: 3, height: PanelLayout.circleDiameter)
                        .offset(x: -(PanelLayout.columnSpacing / 2 + 1.5))
                        .allowsHitTesting(false)
                }
            }
            // Extend the drop area left across the whole column gap (the bar is drawn in it) without moving layout:
            // +gap leading padding grows the hit area, the matching negative padding restores the layout width.
            .padding(.leading, Self.gapHitInset)
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                drop.target = nil
                return handleDrop(items, insertBefore: slot)
            } isTargeted: { targeted in
                if targeted {
                    drop.target = slot
                } else if drop.target == slot {
                    drop.target = nil
                }
            }
            .padding(.leading, -Self.gapHitInset)
    }

    private func handleDrop(_ items: [String], insertBefore slot: Int) -> Bool {
        guard let raw = items.first(where: { $0.hasPrefix(Self.payloadPrefix) }),
              let id = UUID(uuidString: String(raw.dropFirst(Self.payloadPrefix.count))),
              let from = buttons.firstIndex(where: { $0.id == id }) else { return false }
        let to = Reorder.finalIndex(from: from, insertBefore: slot, count: buttons.count)
        return coordinator.move(id: id, to: to)
    }
}
