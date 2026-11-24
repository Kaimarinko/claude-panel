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

    public init(
        id: UUID = UUID(),
        name: String,
        prompt: String,
        icon: String = PanelButton.defaultIcon,
        ringColor: String = PanelButton.defaultRingColor,
        folder: String = PanelButton.defaultFolder
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.icon = icon
        self.ringColor = ringColor
        self.folder = folder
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
