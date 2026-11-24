import Foundation

public enum ColorHex {
    public struct RGB: Equatable, Sendable {
        public let r: Double
        public let g: Double
        public let b: Double

        public init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }
    }

    /// Parses "#RRGGBB" or "RRGGBB". Returns nil for anything else.
    public static func parse(_ hex: String) -> RGB? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else {
            return nil
        }
        return RGB(
            r: Double((value >> 16) & 0xFF) / 255,
            g: Double((value >> 8) & 0xFF) / 255,
            b: Double(value & 0xFF) / 255
        )
    }

    /// Formats 0...1 components as "#RRGGBB", clamping out-of-range values.
    public static func format(r: Double, g: Double, b: Double) -> String {
        func channel(_ x: Double) -> Int { x.isNaN ? 0 : Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(r), channel(g), channel(b))
    }
}
