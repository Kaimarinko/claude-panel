/// What a button does when pressed.
public enum PressMode: String, Codable, CaseIterable, Sendable {
    /// Open a new Claude Code session with the prompt filled in; the user presses Enter.
    case fill
    /// As .fill, then press Enter automatically (default folder only).
    case fillAndSend
    /// Run the prompt in a background command-line session with read-only tools.
    case background
}
