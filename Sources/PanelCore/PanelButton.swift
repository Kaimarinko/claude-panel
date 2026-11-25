import Foundation

public struct PanelButton: Codable, Identifiable, Equatable, Sendable {
    public static let defaultIcon = "play.fill"
    public static let defaultRingColor = "#8E8E93"
    public static var defaultFolder: String { NSHomeDirectory() + "/Desktop/Claude" }

    public var id: UUID
    public var name: String
    public var prompt: String
    public var icon: String
    public var ringColor: String
    public var folder: String
    public var mode: PressMode

    public init(
        id: UUID = UUID(),
        name: String,
        prompt: String,
        icon: String = PanelButton.defaultIcon,
        ringColor: String = PanelButton.defaultRingColor,
        folder: String = PanelButton.defaultFolder,
        mode: PressMode = .fill
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.icon = icon
        self.ringColor = ringColor
        self.folder = folder
        self.mode = mode
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, prompt, icon, ringColor, folder, mode
        /// Written as a mirror for v1.1 (which ignores `mode`); read only when `mode` is absent.
        case autoSend
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        prompt = try c.decode(String.self, forKey: .prompt)
        icon = try c.decode(String.self, forKey: .icon)
        ringColor = try c.decode(String.self, forKey: .ringColor)
        folder = try c.decode(String.self, forKey: .folder)
        if let raw = try c.decodeIfPresent(String.self, forKey: .mode) {
            // An unknown value (a newer build's mode) falls back to the safest behaviour; it is deliberately
            // not kept, so a newer build's mode can't run under this build's rules.
            mode = PressMode(rawValue: raw) ?? .fill
        } else {
            mode = (try c.decodeIfPresent(Bool.self, forKey: .autoSend) ?? false) ? .fillAndSend : .fill
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(icon, forKey: .icon)
        try c.encode(ringColor, forKey: .ringColor)
        try c.encode(folder, forKey: .folder)
        try c.encode(mode, forKey: .mode)
        try c.encode(mode == .fillAndSend, forKey: .autoSend)   // read only by v1.1; mode wins on decode
    }

    /// Auto-send only works for the default folder: other folders show a trust prompt that an
    /// automatic Enter could accept.
    public var autoSendEligible: Bool { LinkBuilder.linkFolder(for: folder) == nil }
    public var willAutoSend: Bool { mode == .fillAndSend && autoSendEligible }
    public var runsInBackground: Bool { mode == .background }

    /// A copy that can never carry .fillAndSend for an ineligible folder.
    public func sanitised() -> PanelButton {
        var copy = self
        if copy.mode == .fillAndSend && !autoSendEligible { copy.mode = .fill }
        return copy
    }
}

public struct ButtonFile: Codable, Equatable, Sendable {
    public var version: Int
    public var buttons: [PanelButton]

    public init(version: Int, buttons: [PanelButton]) {
        self.version = version
        self.buttons = buttons
    }
}
