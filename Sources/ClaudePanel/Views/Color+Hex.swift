import PanelCore
import SwiftUI

extension Color {
    /// Falls back to the default grey for an unparseable hex. The validator stops bad hex
    /// being saved, so this only shows for a hand-edited file.
    init(hex: String) {
        let rgb = ColorHex.parse(hex) ?? ColorHex.parse(PanelButton.defaultRingColor)!
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }
}
