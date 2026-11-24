import PanelCore
import SwiftUI

struct ButtonGridView: View {
    let buttons: [PanelButton]
    @EnvironmentObject private var coordinator: PanelCoordinator

    private let columns = Array(
        repeating: GridItem(.fixed(PanelLayout.slotWidth), spacing: PanelLayout.columnSpacing),
        count: PanelLayout.columns
    )

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: PanelLayout.rowSpacing) {
            ForEach(Array(buttons.enumerated()), id: \.element.id) { index, button in
                ButtonCircleView(button: button, index: index)
                    .draggable(button.id.uuidString)
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                        coordinator.move(id: id, to: index)
                        return true
                    }
            }
            PlusSlotView(index: buttons.count)
        }
        .frame(width: PanelLayout.gridWidth, alignment: .leading)
    }
}
