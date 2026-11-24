import PanelCore
import SwiftUI

struct PlusSlotView: View {
    let index: Int
    @EnvironmentObject private var coordinator: PanelCoordinator

    var body: some View {
        VStack(spacing: PanelLayout.labelGap) {
            ZStack {
                Circle().strokeBorder(style: StrokeStyle(lineWidth: 3, dash: [5, 4]))
                Image(systemName: "plus").font(.system(size: 20, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.6))
            .frame(width: PanelLayout.circleDiameter, height: PanelLayout.circleDiameter)
            .contentShape(Circle())
            .onTapGesture { coordinator.showEditor(existing: nil, slotIndex: index) }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Add a button")
            .accessibilityAction { coordinator.showEditor(existing: nil, slotIndex: index) }

            Color.clear.frame(width: PanelLayout.slotWidth, height: PanelLayout.labelHeight)
        }
        .help("Add a button")
    }
}
