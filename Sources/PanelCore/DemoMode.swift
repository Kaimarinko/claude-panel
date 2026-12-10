import Foundation

/// `--demo`: made-up buttons in a throwaway file, shown in a window that screenshots can see.
/// For README images and screen recordings. A normal launch never uses it, and the real
/// buttons.json is never read or written while it runs.
public enum DemoMode {
    public static let flag = "--demo"

    public static func isRequested(_ arguments: [String]) -> Bool {
        arguments.contains(flag)
    }

    /// Fictional buttons covering all three press modes.
    public static let buttons: [PanelButton] = [
        PanelButton(
            name: "Meeting follow-up",
            prompt: "Read my latest meeting notes. List next steps with owners, then draft the follow-up email.",
            icon: "doc.text", ringColor: "#30D158", mode: .background
        ),
        PanelButton(
            name: "Draft reply",
            prompt: "Draft a reply to the email I paste next, in my voice.",
            icon: "envelope", ringColor: "#0A84FF", mode: .fill
        ),
        PanelButton(
            name: "Account brief",
            prompt: "Build a one-page brief on the account I name: usage, billing, open issues.",
            icon: "chart.bar", ringColor: "#FF9F0A", mode: .background
        ),
        PanelButton(
            name: "Next steps",
            prompt: "Summarise where today's work stands and what's left.",
            icon: "checklist", ringColor: "#BF5AF2", mode: .fillAndSend
        ),
        PanelButton(
            name: "Inbox triage",
            prompt: "Summarise my unread email and flag anything that needs an investigation.",
            icon: "tray.full", ringColor: "#64D2FF", mode: .background
        ),
        PanelButton(
            name: "Review draft",
            prompt: "Review the draft I paste next the way my manager would.",
            icon: "eye", ringColor: "#FF375F", mode: .fill
        ),
    ]

    /// Writes the demo buttons to a fresh file in `directory` and returns a store for it.
    /// Any earlier demo file there is replaced, so each launch starts from the same six buttons.
    public static func makeStore(
        in directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudePanelDemo")
    ) throws -> ButtonStore {
        let store = ButtonStore(fileURL: directory.appendingPathComponent("buttons.json"))
        let fm = FileManager.default
        for url in [store.fileURL, store.previousURL] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try store.save(buttons, expectedSnapshot: nil)
        return store
    }
}
