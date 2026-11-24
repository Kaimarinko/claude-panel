import Foundation

public enum Reorder {
    /// Final index for `PanelModel.move(id:toIndex:)` when the dragged item at `from`
    /// is dropped *before* the item currently at `insertBefore`;
    /// `insertBefore == count` means drop at the end.
    public static func finalIndex(from: Int, insertBefore: Int, count: Int) -> Int {
        let raw = from < insertBefore ? insertBefore - 1 : insertBefore
        return min(max(raw, 0), max(count - 1, 0))
    }
}
