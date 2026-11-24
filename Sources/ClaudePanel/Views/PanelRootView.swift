import SwiftUI

struct PanelRootView: View {
    @EnvironmentObject private var coordinator: PanelCoordinator

    var body: some View {
        ZStack(alignment: .topLeading) {
            WindowDragHandle(makeMenu: { coordinator.makeBackgroundMenu() })
            Text("Claude Panel").foregroundStyle(.white).padding(16).allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
