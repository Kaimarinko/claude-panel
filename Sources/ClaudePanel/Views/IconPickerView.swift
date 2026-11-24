import SwiftUI

struct IconPickerView: View {
    @Binding var icon: String

    static let curated = [
        "play.fill", "envelope", "tray.full", "paperplane", "bell", "calendar", "clock",
        "chart.bar", "chart.line.uptrend.xyaxis", "tablecells", "dollarsign.circle", "creditcard",
        "person", "person.2", "building.2", "cross.case", "stethoscope", "heart.text.square",
        "doc.text", "doc.richtext", "folder", "arrow.down.doc", "checklist", "list.bullet",
        "square.and.pencil", "pencil", "text.bubble", "bubble.left.and.bubble.right", "phone",
        "video", "mic", "waveform", "magnifyingglass", "link", "bolt", "sparkles", "star",
        "flag", "target", "lightbulb", "arrow.clockwise", "gearshape",
    ]

    private let columns = Array(repeating: GridItem(.fixed(28), spacing: 4), count: 9)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                ForEach(Self.curated, id: \.self) { name in
                    Image(systemName: name)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(icon == name ? Color.accentColor.opacity(0.35) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { icon = name }
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(name)
                        .help(name)
                }
            }
            TextField("Any SF Symbol name", text: $icon)
        }
    }
}
