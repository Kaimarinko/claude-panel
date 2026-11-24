import CoreGraphics

public enum PanelLayout {
    public static let columns = 4
    public static let padding: CGFloat = 16
    public static let slotWidth: CGFloat = 64
    public static let circleDiameter: CGFloat = 56
    public static let labelGap: CGFloat = 4
    public static let labelHeight: CGFloat = 18
    public static let columnSpacing: CGFloat = 10
    public static let rowSpacing: CGFloat = 10
    public static let errorHeight: CGFloat = 120

    public static var rowHeight: CGFloat { circleDiameter + labelGap + labelHeight }

    public static var gridWidth: CGFloat {
        slotWidth * CGFloat(columns) + columnSpacing * CGFloat(columns - 1)
    }

    /// Rows needed for `buttonCount` buttons plus the plus slot.
    public static func rows(buttonCount: Int) -> Int {
        (buttonCount + 1 + columns - 1) / columns
    }

    public static func size(buttonCount: Int) -> CGSize {
        let rows = CGFloat(Self.rows(buttonCount: buttonCount))
        return CGSize(
            width: padding * 2 + gridWidth,
            height: padding * 2 + rowHeight * rows + rowSpacing * (rows - 1)
        )
    }

    public static var errorSize: CGSize {
        CGSize(width: padding * 2 + gridWidth, height: errorHeight)
    }

    /// The circle of slot `index`, in panel coordinates with a top-left origin.
    public static func slotCircleRect(index: Int) -> CGRect {
        let column = CGFloat(index % columns)
        let row = CGFloat(index / columns)
        return CGRect(
            x: padding + column * (slotWidth + columnSpacing) + (slotWidth - circleDiameter) / 2,
            y: padding + row * (rowHeight + rowSpacing),
            width: circleDiameter,
            height: circleDiameter
        )
    }

    /// True when at least `minimumOverlap` x `minimumOverlap` points of `frame` are on a screen.
    public static func isUsable(frame: CGRect, screens: [CGRect], minimumOverlap: CGFloat = 40) -> Bool {
        screens.contains { screen in
            let overlap = screen.intersection(frame)
            return !overlap.isNull && overlap.width >= minimumOverlap && overlap.height >= minimumOverlap
        }
    }
}
