/// Numbers button presses so work started by an earlier press can tell it has been superseded.
public struct PressGate: Sendable {
    public private(set) var current = 0

    public init() {}

    public mutating func begin() -> Int {
        current += 1
        return current
    }

    public func isCurrent(_ token: Int) -> Bool { token == current }
}
