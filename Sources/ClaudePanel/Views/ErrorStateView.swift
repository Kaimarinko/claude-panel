import PanelCore
import SwiftUI

struct ErrorStateView: View {
    let path: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Couldn't read buttons.json", systemImage: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.red)
            Text(path)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .help(message)
        }
        .frame(width: PanelLayout.gridWidth, alignment: .leading)
    }
}
