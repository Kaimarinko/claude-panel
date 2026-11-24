import PanelCore
import SwiftUI

struct PanelRootView: View {
    @EnvironmentObject private var model: PanelModel
    @EnvironmentObject private var coordinator: PanelCoordinator

    var body: some View {
        ZStack(alignment: .topLeading) {
            WindowDragHandle(makeMenu: { coordinator.makeBackgroundMenu() })
            Group {
                switch model.state {
                case .ready(let buttons):
                    ButtonGridView(buttons: buttons)
                case .error(let message):
                    ErrorStateView(path: model.filePath, message: message)
                }
            }
            .padding(PanelLayout.padding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }
}
