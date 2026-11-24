import AppKit
import PanelCore
import SwiftUI

struct ColorSwatchesView: View {
    @Binding var hex: String

    static let presets: [(name: String, hex: String)] = [
        ("Grey", "#8E8E93"), ("Green", "#34C759"), ("Blue", "#0A84FF"), ("Purple", "#BF5AF2"),
        ("Pink", "#FF375F"), ("Orange", "#FF9F0A"), ("Yellow", "#FFD60A"), ("Red", "#FF453A"),
    ]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Self.presets, id: \.hex) { preset in
                Circle()
                    .fill(Color(hex: preset.hex))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.primary, lineWidth: 2)
                            .padding(-4)
                            .opacity(hex.uppercased() == preset.hex ? 1 : 0)
                    )
                    .contentShape(Circle())
                    .onTapGesture { hex = preset.hex }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(preset.name)
                    .help(preset.name)
            }
            ColorPicker("Custom", selection: customColor, supportsOpacity: false)
                .labelsHidden()
                .help("Custom colour")
        }
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(hex: hex) },
            set: { newColor in
                // Resolve in a fixed appearance so dynamic colours convert the same way every time.
                var converted: NSColor?
                NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
                    converted = NSColor(newColor).usingColorSpace(.sRGB)
                }
                guard let srgb = converted else { return }
                hex = ColorHex.format(
                    r: Double(srgb.redComponent),
                    g: Double(srgb.greenComponent),
                    b: Double(srgb.blueComponent)
                )
            }
        )
    }
}
