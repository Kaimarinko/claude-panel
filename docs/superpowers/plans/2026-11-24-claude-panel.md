# Claude Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a floating, draggable macOS panel of user-defined circular buttons. Each button opens a new Claude Code session in the Claude desktop app with a saved prompt prefilled.

**Architecture:** A Swift Package with two targets. `PanelCore` is a library with no AppKit: the model, JSON storage, link building, validation and layout maths, all unit-tested with Swift Testing. `ClaudePanel` is the executable: an AppKit `NSPanel` hosting SwiftUI views, plus a coordinator that bridges button presses, popovers, menus and login items. `build.sh` turns the release binary into an ad-hoc-signed `.app` in `~/Applications`.

**Tech Stack:** Swift 6.4 toolchain in Swift 5 language mode (`swift-tools-version:5.9`), SwiftPM, AppKit, SwiftUI, Combine, ServiceManagement, and Swift Testing. Xcode is not installed; everything builds with Command Line Tools only.

**Spec:** `docs/superpowers/specs/2026-11-24-claude-panel-design.md`

**Facts verified before writing this plan (24/11/2026):**
- `swift test` with **Swift Testing** (`import Testing`) works with Command Line Tools only. **XCTest does not**: `unable to resolve module dependency: 'XCTest'`. Never use XCTest in this repo.
- The prompt cap in Claude.app's `claude://code/new` handler is `pN = 14336`, applied as `.slice(0, pN)`, so it counts UTF-16 code units. The value comes from the nearest definition to the handler in `app.asar`. Task 9 confirms it live.
- The link prefills the prompt only; the user presses Enter. A leading `/` is converted to `／` by the app.

**Repo root:** `/Users/kaimarinko/Desktop/Claude/Tools/claude-panel` (already `git init`-ed on `main`, with the spec committed). All paths below are relative to it.

**Commit trailer:** every commit message ends with a blank line followed by
`Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`

---

## File structure

```
Package.swift                         SwiftPM manifest: PanelCore lib, ClaudePanel exe, PanelCoreTests
.gitignore
README.md                             What it is, how to build, where data lives, verified behaviour
build.sh                              test → release build → .app bundle → ad-hoc sign → install → launch
Resources/Info.plist                  Bundle metadata (LSUIElement, bundle id)

Sources/PanelCore/
  PanelButton.swift                   PanelButton + ButtonFile models and defaults
  ColorHex.swift                      "#RRGGBB" parse/format
  LinkBuilder.swift                   claude://code/new URL, slash and cap checks
  ButtonStore.swift                   buttons.json load/save, previous copy, corrupt detection
  PanelModel.swift                    ObservableObject: state, add/update/duplicate/delete/move
  ButtonValidator.swift               Editor validation (errors vs notes)
  PanelLayout.swift                   Grid constants, panel size, slot rects, on-screen check

Sources/ClaudePanel/
  App.swift                           @main entry point
  AppDelegate.swift                   Single-instance guard, wiring
  FloatingPanel.swift                 NSPanel subclass (floating, non-activating, no screen sharing)
  HoverContainerView.swift            Root NSView with hover tracking
  WindowDragHandle.swift              Background view: drag to move window, background right-click menu
  ClosureMenuItem.swift               NSMenuItem with a closure
  LoginItem.swift                     SMAppService with LaunchAgent fallback
  PanelCoordinator.swift              Runs buttons, editor popover, alerts, background menu
  PanelController.swift               Window setup, sizing, position, fade
  Views/PanelRootView.swift
  Views/ButtonGridView.swift
  Views/ButtonCircleView.swift
  Views/PlusSlotView.swift
  Views/ErrorStateView.swift
  Views/ButtonEditorView.swift
  Views/IconPickerView.swift
  Views/ColorSwatchesView.swift
  Views/Color+Hex.swift

Tests/PanelCoreTests/
  ColorHexTests.swift
  LinkBuilderTests.swift
  ButtonStoreTests.swift
  PanelModelTests.swift
  ButtonValidatorTests.swift
  PanelLayoutTests.swift
```

---

### Task 0: Scaffold the package and create the GitHub repo

**Files:**
- Create: `Package.swift`, `.gitignore`, `README.md`, `Sources/PanelCore/PanelButton.swift`, `Tests/PanelCoreTests/PanelButtonTests.swift`

- [ ] **Step 1: Write `Package.swift`**

```swift
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudePanel",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PanelCore"),
        .executableTarget(name: "ClaudePanel", dependencies: ["PanelCore"]),
        .testTarget(name: "PanelCoreTests", dependencies: ["PanelCore"]),
    ]
)
```

- [ ] **Step 2: Write `.gitignore`**

```
.build/
.swiftpm/
*.xcodeproj
.DS_Store
```

- [ ] **Step 3: Write the failing model test** `Tests/PanelCoreTests/PanelButtonTests.swift`

```swift
import Foundation
import Testing
@testable import PanelCore

struct PanelButtonTests {
    @Test func defaultsMatchTheSpec() {
        let button = PanelButton(name: "Inbox", prompt: "Run it")
        #expect(button.icon == "play.fill")
        #expect(button.ringColor == "#8E8E93")
        #expect(button.folder == NSHomeDirectory() + "/Desktop/Claude")
    }

    @Test func encodesAndDecodesLosslessly() throws {
        let file = ButtonFile(version: 1, buttons: [PanelButton(name: "A", prompt: "a\nb", icon: "tray.full", ringColor: "#34C759", folder: "/tmp/a b")])
        let data = try JSONEncoder().encode(file)
        #expect(try JSONDecoder().decode(ButtonFile.self, from: data) == file)
    }
}
```

- [ ] **Step 4: Run it to confirm it fails**

Run: `swift test 2>&1 | tail -5`
Expected: a build failure with `cannot find 'PanelButton' in scope`.

- [ ] **Step 5: Write `Sources/PanelCore/PanelButton.swift`**

```swift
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
```

- [ ] **Step 6: Run the tests to confirm they pass**

Run: `swift test 2>&1 | grep -E "✔|✘|error" | tail -5`
Expected: `✔ Test run with 2 tests ... passed`

- [ ] **Step 7: Write a placeholder `README.md`**

```markdown
# Claude Panel

A floating macOS panel of buttons. Each button opens a new Claude Code session in the
Claude desktop app with a saved prompt filled in, ready to send.

Design: `docs/superpowers/specs/2026-11-24-claude-panel-design.md`
```

- [ ] **Step 8: Commit**

```bash
git add Package.swift .gitignore README.md Sources Tests
git commit -m "Scaffold package with PanelButton model

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step 9: Create the private GitHub repo under the personal account and push**

The user authorised this on 24/11/2026: private, under the personal account `Kaimarinko`, not the employer's org.

Run: `gh repo create Kaimarinko/claude-panel --private --source=. --remote=origin --push`
Expected: `✓ Created repository Kaimarinko/claude-panel on GitHub` and `✓ Pushed commits`.
Then run `gh repo view Kaimarinko/claude-panel --json visibility -q .visibility`. Expected output: `PRIVATE`.

---

### Task 1: ColorHex

**Files:**
- Create: `Sources/PanelCore/ColorHex.swift`
- Test: `Tests/PanelCoreTests/ColorHexTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import PanelCore

struct ColorHexTests {
    @Test func parsesSixDigitHexWithOrWithoutHash() {
        #expect(ColorHex.parse("#FF0000") == ColorHex.RGB(r: 1, g: 0, b: 0))
        #expect(ColorHex.parse("00ff00") == ColorHex.RGB(r: 0, g: 1, b: 0))
    }

    @Test(arguments: ["", "#FFF", "#GGGGGG", "+12345", "#1234567", "#12 456"])
    func rejectsInvalidHex(_ value: String) {
        #expect(ColorHex.parse(value) == nil)
    }

    @Test func formatsAndClamps() {
        #expect(ColorHex.format(r: 1, g: 0.5, b: 0) == "#FF8000")
        #expect(ColorHex.format(r: 2, g: -1, b: 0) == "#FF0000")
    }

    @Test func roundTripsPresetColours() throws {
        for hex in ["#8E8E93", "#34C759", "#0A84FF", "#BF5AF2", "#FF375F", "#FF9F0A", "#FFD60A", "#FF453A"] {
            let rgb = try #require(ColorHex.parse(hex))
            #expect(ColorHex.format(r: rgb.r, g: rgb.g, b: rgb.b) == hex)
        }
    }
}
```

- [ ] **Step 2: Run them to confirm they fail**

Run: `swift test --filter ColorHexTests 2>&1 | tail -3`
Expected: a build failure with `cannot find 'ColorHex' in scope`.

- [ ] **Step 3: Write `Sources/PanelCore/ColorHex.swift`**

```swift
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
        func channel(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(r), channel(g), channel(b))
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

Run: `swift test --filter ColorHexTests 2>&1 | grep -E "✔ Test run|✘" `
Expected: `✔ Test run with ... passed`

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/ColorHex.swift Tests/PanelCoreTests/ColorHexTests.swift
git commit -m "Add ColorHex parse and format

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: LinkBuilder

**Files:**
- Create: `Sources/PanelCore/LinkBuilder.swift`
- Test: `Tests/PanelCoreTests/LinkBuilderTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import PanelCore

struct LinkBuilderTests {
    @Test func roundTripsAwkwardCharacters() throws {
        let prompt = "a&b=c?d#e+f%g 100%\nline two 🙂 /x"
        let folder = "/Users/k/Desktop/Claude/Key Accounts/A&B"
        let url = try #require(LinkBuilder.url(prompt: prompt, folder: folder))
        #expect(url.scheme == "claude")
        #expect(url.host == "code")
        #expect(url.path == "/new")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items == [URLQueryItem(name: "q", value: prompt), URLQueryItem(name: "folder", value: folder)])
    }

    @Test func encodesPlusAndSpaceSoTheyCannotBeMisread() throws {
        let url = try #require(LinkBuilder.url(prompt: "a+b c&d", folder: "/x y"))
        #expect(url.absoluteString == "claude://code/new?q=a%2Bb%20c%26d&folder=%2Fx%20y")
    }

    @Test func detectsLeadingSlash() {
        #expect(LinkBuilder.startsWithSlash("/context"))
        #expect(LinkBuilder.startsWithSlash("  \n/context"))
        #expect(!LinkBuilder.startsWithSlash("Run /context"))
    }

    @Test func capCountsUTF16Units() {
        #expect(LinkBuilder.promptCap == 14_336)
        #expect(!LinkBuilder.isOverCap(String(repeating: "a", count: 14_336)))
        #expect(LinkBuilder.isOverCap(String(repeating: "a", count: 14_337)))
        // Each 🙂 is 2 UTF-16 units: 7,169 of them = 14,338 units.
        #expect(LinkBuilder.isOverCap(String(repeating: "🙂", count: 7_169)))
    }
}
```

- [ ] **Step 2: Run them to confirm they fail**

Run: `swift test --filter LinkBuilderTests 2>&1 | tail -3`
Expected: a build failure with `cannot find 'LinkBuilder' in scope`.

- [ ] **Step 3: Write `Sources/PanelCore/LinkBuilder.swift`**

```swift
import Foundation

public enum LinkBuilder {
    /// Claude.app slices the prompt to this many UTF-16 units (`pN = 14336`, read from
    /// app.asar on 24/11/2026).
    public static let promptCap = 14_336

    /// RFC 3986 unreserved characters only. Everything else, including `+`, `&`, `/` and
    /// space, is percent-encoded so the app's URLSearchParams can't misread it.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    public static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    public static func url(prompt: String, folder: String) -> URL? {
        URL(string: "claude://code/new?q=\(encode(prompt))&folder=\(encode(folder))")
    }

    public static func startsWithSlash(_ prompt: String) -> Bool {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/")
    }

    public static func isOverCap(_ prompt: String) -> Bool {
        prompt.utf16.count > promptCap
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

Run: `swift test --filter LinkBuilderTests 2>&1 | grep -E "✔ Test run|✘"`
Expected: `✔ Test run with 4 tests ... passed`

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/LinkBuilder.swift Tests/PanelCoreTests/LinkBuilderTests.swift
git commit -m "Add LinkBuilder for claude://code/new links

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: ButtonStore

**Files:**
- Create: `Sources/PanelCore/ButtonStore.swift`
- Test: `Tests/PanelCoreTests/ButtonStoreTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import PanelCore

struct ButtonStoreTests {
    // Swift Testing makes a fresh instance per test, so each test gets its own folder.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: ButtonStore { ButtonStore(fileURL: dir.appendingPathComponent("buttons.json")) }

    @Test func missingFileLoadsAsMissing() {
        #expect(store.load() == .missing)
    }

    @Test func saveThenLoadIsLossless() throws {
        let buttons = [
            PanelButton(name: "Inbox", prompt: "Run the daily-inbox-triage skill\nthen stop", icon: "tray.full", ringColor: "#34C759", folder: "/tmp/a b"),
            PanelButton(name: "🙂", prompt: "a&b", folder: "/x"),
        ]
        try store.save(buttons)
        #expect(store.load() == .loaded(buttons))
    }

    @Test func keepsThePreviousVersionBeforeEachSave() throws {
        let first = [PanelButton(name: "One", prompt: "1", folder: "/x")]
        let second = first + [PanelButton(name: "Two", prompt: "2", folder: "/x")]
        try store.save(first)
        #expect(!FileManager.default.fileExists(atPath: store.previousURL.path))
        try store.save(second)
        let previous = try JSONDecoder().decode(ButtonFile.self, from: Data(contentsOf: store.previousURL))
        #expect(previous.buttons == first)
        #expect(store.load() == .loaded(second))
    }

    @Test func unparseableFileIsCorrupt() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.fileURL)
        guard case .corrupt = store.load() else {
            Issue.record("expected .corrupt")
            return
        }
    }

    @Test func unknownVersionIsCorrupt() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version": 2, "buttons": []}"#.utf8).write(to: store.fileURL)
        guard case .corrupt(let message) = store.load() else {
            Issue.record("expected .corrupt")
            return
        }
        #expect(message.contains("version 2"))
    }

    @Test func defaultStoreLivesInApplicationSupport() {
        #expect(ButtonStore.defaultStore().fileURL.path.hasSuffix("Library/Application Support/Claude Panel/buttons.json"))
    }
}
```

- [ ] **Step 2: Run them to confirm they fail**

Run: `swift test --filter ButtonStoreTests 2>&1 | tail -3`
Expected: a build failure with `cannot find 'ButtonStore' in scope`.

- [ ] **Step 3: Write `Sources/PanelCore/ButtonStore.swift`**

```swift
import Foundation

public enum LoadResult: Equatable, Sendable {
    case loaded([PanelButton])
    case missing
    case corrupt(String)
}

public struct ButtonStore: Sendable {
    public static let currentVersion = 1

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var previousURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("buttons.previous.json")
    }

    public static func defaultStore() -> ButtonStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ButtonStore(fileURL: base.appendingPathComponent("Claude Panel/buttons.json"))
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .missing }
        do {
            let data = try Data(contentsOf: fileURL)
            let file = try JSONDecoder().decode(ButtonFile.self, from: data)
            guard file.version == Self.currentVersion else {
                return .corrupt("Unsupported version \(file.version); this app reads version \(Self.currentVersion).")
            }
            return .loaded(file.buttons)
        } catch {
            return .corrupt(String(describing: error))
        }
    }

    /// Copies the current file to buttons.previous.json, then writes atomically.
    /// Callers must not call this while the file is corrupt (PanelModel enforces that).
    public func save(_ buttons: [PanelButton]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: fileURL.path) {
            if fm.fileExists(atPath: previousURL.path) {
                try fm.removeItem(at: previousURL)
            }
            try fm.copyItem(at: fileURL, to: previousURL)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(ButtonFile(version: Self.currentVersion, buttons: buttons))
        try data.write(to: fileURL, options: .atomic)
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

Run: `swift test --filter ButtonStoreTests 2>&1 | grep -E "✔ Test run|✘"`
Expected: `✔ Test run with 6 tests ... passed`

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/ButtonStore.swift Tests/PanelCoreTests/ButtonStoreTests.swift
git commit -m "Add ButtonStore with previous-copy and corrupt detection

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: PanelModel

**Files:**
- Create: `Sources/PanelCore/PanelModel.swift`
- Test: `Tests/PanelCoreTests/PanelModelTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import PanelCore

@MainActor
struct PanelModelTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var fileURL: URL { dir.appendingPathComponent("buttons.json") }

    func makeModel() -> PanelModel { PanelModel(store: ButtonStore(fileURL: fileURL)) }
    func names(_ model: PanelModel) -> [String] { model.buttons.map(\.name) }

    func seeded(_ names: [String]) -> PanelModel {
        let model = makeModel()
        for name in names {
            #expect(model.add(PanelButton(name: name, prompt: "prompt " + name, folder: "/x")))
        }
        return model
    }

    @Test func missingFileStartsEmptyWithoutWriting() {
        let model = makeModel()
        #expect(model.state == .ready([]))
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func addPersistsAcrossReloads() {
        _ = seeded(["A", "B"])
        #expect(names(makeModel()) == ["A", "B"])
    }

    @Test func updateReplacesTheMatchingButton() {
        let model = seeded(["A", "B"])
        var b = model.buttons[1]
        b.name = "B2"
        b.ringColor = "#FF453A"
        #expect(model.update(b))
        #expect(makeModel().buttons[1] == b)
    }

    @Test func duplicateInsertsACopyAfterTheOriginal() {
        let model = seeded(["A", "B"])
        let a = model.buttons[0]
        #expect(model.duplicate(id: a.id))
        #expect(names(model) == ["A", "A", "B"])
        let copy = model.buttons[1]
        #expect(copy.id != a.id)
        #expect(copy.prompt == a.prompt)
        #expect(copy.icon == a.icon)
        #expect(copy.ringColor == a.ringColor)
        #expect(copy.folder == a.folder)
    }

    @Test func deleteRemovesTheButton() {
        let model = seeded(["A", "B", "C"])
        #expect(model.delete(id: model.buttons[1].id))
        #expect(names(makeModel()) == ["A", "C"])
    }

    @Test func moveForwardAndBackward() {
        let model = seeded(["A", "B", "C", "D"])
        #expect(model.move(id: model.buttons[0].id, toIndex: 2))
        #expect(names(model) == ["B", "C", "A", "D"])
        #expect(model.move(id: model.buttons[3].id, toIndex: 0))
        #expect(names(model) == ["D", "B", "C", "A"])
        #expect(names(makeModel()) == ["D", "B", "C", "A"])
    }

    @Test func corruptFileBlocksChangesAndIsLeftUntouched() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let broken = Data("{ broken".utf8)
        try broken.write(to: fileURL)
        let model = makeModel()
        guard case .error = model.state else {
            Issue.record("expected error state")
            return
        }
        #expect(model.add(PanelButton(name: "A", prompt: "a", folder: "/x")) == false)
        #expect(model.lastSaveError != nil)
        #expect(try Data(contentsOf: fileURL) == broken)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("buttons.previous.json").path))
    }

    @Test func unknownIdIsReported() {
        let model = seeded(["A"])
        #expect(model.delete(id: UUID()) == false)
        #expect(model.lastSaveError == "That button no longer exists.")
        #expect(names(model) == ["A"])
    }
}
```

- [ ] **Step 2: Run them to confirm they fail**

Run: `swift test --filter PanelModelTests 2>&1 | tail -3`
Expected: a build failure with `cannot find 'PanelModel' in scope`.

- [ ] **Step 3: Write `Sources/PanelCore/PanelModel.swift`**

```swift
import Combine
import Foundation

@MainActor
public final class PanelModel: ObservableObject {
    public enum State: Equatable {
        case ready([PanelButton])
        case error(String)
    }

    @Published public private(set) var state: State
    public private(set) var lastSaveError: String?
    private let store: ButtonStore

    public init(store: ButtonStore) {
        self.store = store
        switch store.load() {
        case .loaded(let buttons): state = .ready(buttons)
        case .missing: state = .ready([])
        case .corrupt(let message): state = .error(message)
        }
    }

    public var filePath: String { store.fileURL.path }

    public var buttons: [PanelButton] {
        if case .ready(let buttons) = state { return buttons }
        return []
    }

    @discardableResult
    public func add(_ button: PanelButton) -> Bool {
        mutate { list in
            list.append(button)
            return true
        }
    }

    @discardableResult
    public func update(_ button: PanelButton) -> Bool {
        mutate { list in
            guard let index = list.firstIndex(where: { $0.id == button.id }) else { return false }
            list[index] = button
            return true
        }
    }

    @discardableResult
    public func duplicate(id: UUID) -> Bool {
        mutate { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
            var copy = list[index]
            copy.id = UUID()
            list.insert(copy, at: index + 1)
            return true
        }
    }

    @discardableResult
    public func delete(id: UUID) -> Bool {
        mutate { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
            list.remove(at: index)
            return true
        }
    }

    /// Moves the button so it ends up at `toIndex` in the resulting list.
    @discardableResult
    public func move(id: UUID, toIndex: Int) -> Bool {
        mutate { list in
            guard let from = list.firstIndex(where: { $0.id == id }) else { return false }
            let item = list.remove(at: from)
            list.insert(item, at: min(max(toIndex, 0), list.count))
            return true
        }
    }

    private func mutate(_ change: (inout [PanelButton]) -> Bool) -> Bool {
        guard case .ready(var list) = state else {
            lastSaveError = "buttons.json couldn't be read, so changes are turned off until it's fixed."
            return false
        }
        guard change(&list) else {
            lastSaveError = "That button no longer exists."
            return false
        }
        do {
            try store.save(list)
            state = .ready(list)
            lastSaveError = nil
            return true
        } catch {
            lastSaveError = "Couldn't save buttons.json: \(error.localizedDescription)"
            return false
        }
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

Run: `swift test --filter PanelModelTests 2>&1 | grep -E "✔ Test run|✘"`
Expected: `✔ Test run with 8 tests ... passed`

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/PanelModel.swift Tests/PanelCoreTests/PanelModelTests.swift
git commit -m "Add PanelModel with corrupt-file write protection

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: ButtonValidator

**Files:**
- Create: `Sources/PanelCore/ButtonValidator.swift`
- Test: `Tests/PanelCoreTests/ButtonValidatorTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import PanelCore

struct ButtonValidatorTests {
    func run(
        name: String = "Inbox",
        prompt: String = "Run the daily-inbox-triage skill",
        icon: String = "play.fill",
        color: String = "#8E8E93",
        folder: String = "/ok",
        iconExists: Bool = true,
        folderExists: Bool = true
    ) -> ValidationResult {
        ButtonValidator.validate(
            name: name, prompt: prompt, icon: icon, ringColor: color, folder: folder,
            iconExists: { _ in iconExists }, folderExists: { _ in folderExists }
        )
    }

    @Test func validInputHasNoErrorsOrNotes() {
        let result = run()
        #expect(result.isValid)
        #expect(!result.slashNote)
        #expect(!result.overCapNote)
    }

    @Test func blankNameAndPromptAreErrors() {
        let result = run(name: "  ", prompt: "\n ")
        #expect(result.nameError == "Enter a name")
        #expect(result.promptError == "Enter a prompt")
        #expect(!result.isValid)
    }

    @Test func blankOrUnknownIconIsAnError() {
        #expect(run(icon: " ").iconError == "Pick an icon")
        #expect(run(icon: "nope", iconExists: false).iconError == "No symbol called \"nope\"")
    }

    @Test func badColourIsAnError() {
        #expect(run(color: "#12").colorError == "Pick a colour")
    }

    @Test func missingFolderIsAnError() {
        #expect(run(folderExists: false).folderError == "Folder not found")
    }

    @Test func slashAndCapAreNotesNotErrors() {
        let result = run(prompt: "/context " + String(repeating: "a", count: LinkBuilder.promptCap))
        #expect(result.slashNote)
        #expect(result.overCapNote)
        #expect(result.isValid)
    }
}
```

- [ ] **Step 2: Run them to confirm they fail**

Run: `swift test --filter ButtonValidatorTests 2>&1 | tail -3`
Expected: a build failure with `cannot find 'ButtonValidator' in scope`.

- [ ] **Step 3: Write `Sources/PanelCore/ButtonValidator.swift`**

```swift
import Foundation

public struct ValidationResult: Equatable, Sendable {
    public var nameError: String?
    public var promptError: String?
    public var iconError: String?
    public var colorError: String?
    public var folderError: String?
    /// Non-blocking: the prompt starts with "/" and the app will defang it.
    public var slashNote = false
    /// Non-blocking: the app will cut the prompt at LinkBuilder.promptCap.
    public var overCapNote = false

    public init() {}

    public var isValid: Bool {
        [nameError, promptError, iconError, colorError, folderError].allSatisfy { $0 == nil }
    }
}

public enum ButtonValidator {
    public static func validate(
        name: String,
        prompt: String,
        icon: String,
        ringColor: String,
        folder: String,
        iconExists: (String) -> Bool,
        folderExists: (String) -> Bool
    ) -> ValidationResult {
        var result = ValidationResult()
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.nameError = "Enter a name"
        }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.promptError = "Enter a prompt"
        }
        let trimmedIcon = icon.trimmingCharacters(in: .whitespaces)
        if trimmedIcon.isEmpty {
            result.iconError = "Pick an icon"
        } else if !iconExists(trimmedIcon) {
            result.iconError = "No symbol called \"\(trimmedIcon)\""
        }
        if ColorHex.parse(ringColor) == nil {
            result.colorError = "Pick a colour"
        }
        if !folderExists(folder) {
            result.folderError = "Folder not found"
        }
        result.slashNote = LinkBuilder.startsWithSlash(prompt)
        result.overCapNote = LinkBuilder.isOverCap(prompt)
        return result
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

Run: `swift test --filter ButtonValidatorTests 2>&1 | grep -E "✔ Test run|✘"`
Expected: `✔ Test run with 6 tests ... passed`

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/ButtonValidator.swift Tests/PanelCoreTests/ButtonValidatorTests.swift
git commit -m "Add ButtonValidator

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: PanelLayout

**Files:**
- Create: `Sources/PanelCore/PanelLayout.swift`
- Test: `Tests/PanelCoreTests/PanelLayoutTests.swift`

Layout constants: padding 16, slot width 64, circle 56, label 18, gap circle→label 4 (so row height 78), column spacing 10, row spacing 10. This gives a grid width of 286 and a panel width of 318. One row is 110 tall; two rows are 198.

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import Testing
@testable import PanelCore

struct PanelLayoutTests {
    @Test(arguments: [(0, 1), (3, 1), (4, 2), (7, 2), (8, 3)])
    func rowsIncludeThePlusSlot(buttonCount: Int, expectedRows: Int) {
        #expect(PanelLayout.rows(buttonCount: buttonCount) == expectedRows)
    }

    @Test func concreteSizes() {
        #expect(PanelLayout.gridWidth == 286)
        #expect(PanelLayout.size(buttonCount: 0) == CGSize(width: 318, height: 110))
        #expect(PanelLayout.size(buttonCount: 3) == CGSize(width: 318, height: 110))
        #expect(PanelLayout.size(buttonCount: 4) == CGSize(width: 318, height: 198))
        #expect(PanelLayout.errorSize == CGSize(width: 318, height: 120))
    }

    @Test func slotCircleRectsUseTopLeftOrigin() {
        #expect(PanelLayout.slotCircleRect(index: 0) == CGRect(x: 20, y: 16, width: 56, height: 56))
        #expect(PanelLayout.slotCircleRect(index: 3) == CGRect(x: 242, y: 16, width: 56, height: 56))
        #expect(PanelLayout.slotCircleRect(index: 4) == CGRect(x: 20, y: 104, width: 56, height: 56))
    }

    @Test func usableOnlyWithEnoughOverlap() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        #expect(PanelLayout.isUsable(frame: CGRect(x: 1100, y: 700, width: 318, height: 110), screens: screens))
        #expect(!PanelLayout.isUsable(frame: CGRect(x: 5000, y: 700, width: 318, height: 110), screens: screens))
        #expect(!PanelLayout.isUsable(frame: CGRect(x: 1430, y: 700, width: 318, height: 110), screens: screens))
        #expect(!PanelLayout.isUsable(frame: CGRect(x: 100, y: 100, width: 318, height: 110), screens: []))
    }
}
```

- [ ] **Step 2: Run them to confirm they fail**

Run: `swift test --filter PanelLayoutTests 2>&1 | tail -3`
Expected: a build failure with `cannot find 'PanelLayout' in scope`.

- [ ] **Step 3: Write `Sources/PanelCore/PanelLayout.swift`**

```swift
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
```

- [ ] **Step 4: Run the whole suite to confirm it passes**

Run: `swift test 2>&1 | grep -E "✔ Test run|✘"`
Expected: `✔ Test run with ... tests ... passed`, and no `✘`.

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/PanelLayout.swift Tests/PanelCoreTests/PanelLayoutTests.swift
git commit -m "Add PanelLayout sizing and slot maths

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: App shell (window, position, fade, menu, login item, build script)

This task ends with a running app that shows an empty floating panel. The real views come in Task 8.

**Files:**
- Create: `Resources/Info.plist`, `build.sh`, and in `Sources/ClaudePanel/`: `App.swift`, `AppDelegate.swift`, `FloatingPanel.swift`, `HoverContainerView.swift`, `WindowDragHandle.swift`, `ClosureMenuItem.swift`, `LoginItem.swift`, `PanelCoordinator.swift`, `PanelController.swift`, `Views/PanelRootView.swift` (a temporary stub)

- [ ] **Step 1: Write `Resources/Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.kaimarinko.claudepanel</string>
    <key>CFBundleName</key>
    <string>Claude Panel</string>
    <key>CFBundleDisplayName</key>
    <string>Claude Panel</string>
    <key>CFBundleExecutable</key>
    <string>ClaudePanel</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
```

- [ ] **Step 2: Write `build.sh` and make it executable**

```zsh
#!/bin/zsh
# Test, build a release binary, wrap it in an ad-hoc-signed .app, install to ~/Applications, launch.
set -euo pipefail

ROOT="${0:A:h}"
APP_NAME="Claude Panel"
DEST="$HOME/Applications/$APP_NAME.app"
STAGE="$ROOT/.build/$APP_NAME.app"

cd "$ROOT"
swift test
swift build -c release --product ClaudePanel
BIN="$(swift build -c release --show-bin-path)/ClaudePanel"

rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
cp "$BIN" "$STAGE/Contents/MacOS/ClaudePanel"
cp "$ROOT/Resources/Info.plist" "$STAGE/Contents/Info.plist"
codesign --force --sign - "$STAGE"

pkill -x ClaudePanel || true
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R "$STAGE" "$DEST"
open "$DEST"
echo "Installed and launched: $DEST"
```

Run: `chmod +x build.sh`

- [ ] **Step 3: Write `Sources/ClaudePanel/App.swift`**

```swift
import AppKit

@main
enum ClaudePanelApp {
    @MainActor static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
```

- [ ] **Step 4: Write `Sources/ClaudePanel/AppDelegate.swift`**

```swift
import AppKit
import PanelCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: PanelCoordinator?
    private var controller: PanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Guard against two copies (e.g. login item plus a manual launch).
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        let model = PanelModel(store: ButtonStore.defaultStore())
        let loginItem = LoginItem()
        loginItem.applyFirstLaunchDefault()
        let coordinator = PanelCoordinator(model: model, loginItem: loginItem)
        let controller = PanelController(coordinator: coordinator)
        coordinator.controller = controller
        self.coordinator = coordinator
        self.controller = controller
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.panel.orderFrontRegardless()
        return true
    }
}
```

- [ ] **Step 5: Write `Sources/ClaudePanel/FloatingPanel.swift`**

```swift
import AppKit

final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        // All Spaces, not over full-screen apps (no .fullScreenAuxiliary).
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Moving is handled explicitly by WindowDragHandle so button drags can reorder.
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
        // Best effort: newer macOS may ignore this for ScreenCaptureKit (Zoom/Meet). Verified in Task 9.
        sharingType = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
```

- [ ] **Step 6: Write `Sources/ClaudePanel/HoverContainerView.swift`**

```swift
import AppKit

/// Root view of the panel. Reports hover in and out even when another app is active.
final class HoverContainerView: NSView {
    var onHoverChange: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChange?(false) }
}
```

- [ ] **Step 7: Write `Sources/ClaudePanel/WindowDragHandle.swift`**

```swift
import AppKit
import SwiftUI

/// Sits behind the grid. Dragging empty space moves the window; right-clicking shows the panel menu.
struct WindowDragHandle: NSViewRepresentable {
    let makeMenu: () -> NSMenu

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.makeMenu = makeMenu
        return view
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.makeMenu = makeMenu
    }
}

final class DragHandleNSView: NSView {
    var makeMenu: (() -> NSMenu)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        makeMenu?()
    }
}
```

- [ ] **Step 8: Write `Sources/ClaudePanel/ClosureMenuItem.swift`**

```swift
import AppKit

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}
```

- [ ] **Step 9: Write `Sources/ClaudePanel/LoginItem.swift`**

```swift
import Foundation
import ServiceManagement

/// Launch at login. Prefers SMAppService; falls back to a LaunchAgent if SMAppService
/// refuses the ad-hoc-signed app or needs approval.
final class LoginItem {
    static let agentLabel = "com.kaimarinko.claudepanel"
    private static let defaultAppliedKey = "loginDefaultApplied"

    private let agentURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(LoginItem.agentLabel).plist")

    private(set) var lastError: String?

    /// Which route is active, for the README record in Task 9.
    var activeRoute: String {
        if SMAppService.mainApp.status == .enabled { return "SMAppService" }
        if FileManager.default.fileExists(atPath: agentURL.path) { return "LaunchAgent" }
        return "off"
    }

    var isEnabled: Bool { activeRoute != "off" }

    func setEnabled(_ on: Bool) {
        lastError = nil
        if on {
            do {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .enabled { return }
            } catch {
                lastError = "SMAppService: \(error.localizedDescription)"
            }
            // Don't leave a pending SMAppService registration next to the agent (double launch).
            try? SMAppService.mainApp.unregister()
            writeLaunchAgent()
        } else {
            try? SMAppService.mainApp.unregister()
            if FileManager.default.fileExists(atPath: agentURL.path) {
                do { try FileManager.default.removeItem(at: agentURL) }
                catch { lastError = "Couldn't remove \(agentURL.path): \(error.localizedDescription)" }
            }
        }
    }

    /// Launch at login is on by default: enable it once, on first launch.
    func applyFirstLaunchDefault() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.defaultAppliedKey) else { return }
        setEnabled(true)
        defaults.set(true, forKey: Self.defaultAppliedKey)
    }

    private func writeLaunchAgent() {
        guard let executable = Bundle.main.executableURL?.path else {
            lastError = "Couldn't find the app's executable path."
            return
        }
        let plist: [String: Any] = [
            "Label": Self.agentLabel,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
        ]
        do {
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agentURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Couldn't write \(agentURL.path): \(error.localizedDescription)"
        }
    }
}
```

- [ ] **Step 10: Write `Sources/ClaudePanel/PanelCoordinator.swift`** (Task 8 adds the editor methods)

```swift
import AppKit
import Combine
import PanelCore

@MainActor
final class PanelCoordinator: ObservableObject {
    enum RunOutcome: Equatable {
        case opened
        case failed(label: String, detail: String)
    }

    let model: PanelModel
    let loginItem: LoginItem
    weak var controller: PanelController?
    @Published var editorOpen = false

    init(model: PanelModel, loginItem: LoginItem) {
        self.model = model
        self.loginItem = loginItem
    }

    func run(_ button: PanelButton, completion: @escaping (RunOutcome) -> Void) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: button.folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            completion(.failed(label: "Folder missing", detail: "Folder not found: \(button.folder)"))
            return
        }
        guard let url = LinkBuilder.url(prompt: button.prompt, folder: button.folder) else {
            completion(.failed(label: "Bad link", detail: "Couldn't build the claude:// link for this prompt."))
            return
        }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            Task { @MainActor in
                completion(error == nil ? .opened : .failed(label: "Can't open", detail: "Couldn't open Claude"))
            }
        }
    }

    func duplicate(_ button: PanelButton) {
        report(model.duplicate(id: button.id))
    }

    func move(id: UUID, to index: Int) {
        report(model.move(id: id, toIndex: index))
    }

    func confirmDelete(_ button: PanelButton) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Delete \"\(button.name)\"?"
        alert.informativeText = "The version of your buttons before this change is kept in buttons.previous.json."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn {
            report(model.delete(id: button.id))
        }
    }

    func resetPosition() {
        controller?.moveToDefault()
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginItem.setEnabled(on)
        if let error = loginItem.lastError, loginItem.isEnabled != on {
            showAlert("Couldn't change launch at login", error)
        }
    }

    func makeBackgroundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "Reset position") { [weak self] in self?.resetPosition() })
        let login = ClosureMenuItem(title: "Launch at login") { [weak self] in
            guard let self else { return }
            self.setLaunchAtLogin(!self.loginItem.isEnabled)
        }
        login.state = loginItem.isEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Quit Claude Panel") { NSApp.terminate(nil) })
        return menu
    }

    private func report(_ ok: Bool) {
        guard !ok else { return }
        showAlert("Couldn't save your buttons", model.lastSaveError ?? "Unknown error")
    }

    private func showAlert(_ title: String, _ detail: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.runModal()
    }
}
```

- [ ] **Step 11: Write `Sources/ClaudePanel/PanelController.swift`**

```swift
import AppKit
import Combine
import PanelCore
import SwiftUI

@MainActor
final class PanelController {
    static let restingAlpha: CGFloat = 0.5
    static let fadeDuration: TimeInterval = 0.2
    static let screenInset: CGFloat = 16
    private static let leftKey = "panelLeft"
    private static let topKey = "panelTop"

    let panel: FloatingPanel
    let anchorView: HoverContainerView
    private let coordinator: PanelCoordinator
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var isHovering = false

    init(coordinator: PanelCoordinator) {
        self.coordinator = coordinator
        let size = PanelController.size(for: coordinator.model.state)
        panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
        anchorView = HoverContainerView(frame: NSRect(origin: .zero, size: size))
        anchorView.wantsLayer = true
        anchorView.layer?.cornerRadius = 22
        anchorView.layer?.masksToBounds = true

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active

        let hosting = NSHostingView(
            rootView: PanelRootView()
                .environmentObject(coordinator)
                .environmentObject(coordinator.model)
        )
        hosting.sizingOptions = []

        for view in [effect, hosting] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            anchorView.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: anchorView.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: anchorView.trailingAnchor),
                view.topAnchor.constraint(equalTo: anchorView.topAnchor),
                view.bottomAnchor.constraint(equalTo: anchorView.bottomAnchor),
            ])
        }
        panel.contentView = anchorView
        panel.alphaValue = Self.restingAlpha

        anchorView.onHoverChange = { [weak self] hovering in
            self?.isHovering = hovering
            self?.updateAlpha()
        }
        // @Published fires on willSet, so hop a turn before reading the new value.
        coordinator.model.$state
            .sink { [weak self] _ in Task { @MainActor in self?.resizeKeepingTopLeft() } }
            .store(in: &cancellables)
        coordinator.$editorOpen
            .sink { [weak self] _ in Task { @MainActor in self?.updateAlpha() } }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.saveTopLeft() }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ensureOnScreen() }
        })

        restorePosition()
        panel.orderFrontRegardless()
    }

    static func size(for state: PanelModel.State) -> CGSize {
        switch state {
        case .ready(let buttons): return PanelLayout.size(buttonCount: buttons.count)
        case .error: return PanelLayout.errorSize
        }
    }

    func moveToDefault() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        panel.setFrameTopLeftPoint(NSPoint(
            x: visible.maxX - panel.frame.width - Self.screenInset,
            y: visible.maxY - Self.screenInset
        ))
        saveTopLeft()
    }

    /// Slot circle in anchorView coordinates (bottom-left origin), for anchoring popovers.
    func anchorRect(forSlot index: Int) -> NSRect {
        let rect = PanelLayout.slotCircleRect(index: index)
        return NSRect(x: rect.minX, y: anchorView.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func resizeKeepingTopLeft() {
        let size = Self.size(for: coordinator.model.state)
        let frame = panel.frame
        guard frame.size != size else { return }
        panel.setFrame(
            NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height),
            display: true,
            animate: true
        )
        panel.invalidateShadow()
    }

    private func restorePosition() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.leftKey) != nil, defaults.object(forKey: Self.topKey) != nil {
            panel.setFrameTopLeftPoint(NSPoint(x: defaults.double(forKey: Self.leftKey), y: defaults.double(forKey: Self.topKey)))
            ensureOnScreen()
        } else {
            moveToDefault()
        }
    }

    private func ensureOnScreen() {
        if !PanelLayout.isUsable(frame: panel.frame, screens: NSScreen.screens.map(\.visibleFrame)) {
            moveToDefault()
        }
    }

    private func saveTopLeft() {
        let defaults = UserDefaults.standard
        defaults.set(Double(panel.frame.minX), forKey: Self.leftKey)
        defaults.set(Double(panel.frame.maxY), forKey: Self.topKey)
    }

    private func updateAlpha() {
        let target: CGFloat = (isHovering || coordinator.editorOpen) ? 1 : Self.restingAlpha
        let panel = self.panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = target
        }
    }
}
```

- [ ] **Step 12: Write the temporary stub `Sources/ClaudePanel/Views/PanelRootView.swift`**

```swift
import SwiftUI

struct PanelRootView: View {
    @EnvironmentObject private var coordinator: PanelCoordinator

    var body: some View {
        ZStack(alignment: .topLeading) {
            WindowDragHandle(makeMenu: { coordinator.makeBackgroundMenu() })
            Text("Claude Panel").foregroundStyle(.white).padding(16).allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
```

- [ ] **Step 13: Build and fix compile errors**

Run: `swift build 2>&1 | grep -E "error|warning: .*(MainActor|Sendable)" | head -20`
Expected: no `error:` lines. If concurrency errors appear from callbacks, wrap the body in `Task { @MainActor in ... }`, matching the pattern already used in `PanelController`. Don't add `nonisolated(unsafe)`.

- [ ] **Step 14: Build, install and launch**

Run: `./build.sh 2>&1 | tail -3`
Expected: `✔ Test run ... passed` earlier in the output, then `Installed and launched: /Users/kaimarinko/Applications/Claude Panel.app`.

- [ ] **Step 15: Quick manual check of the shell**

Check each of these on screen. The full checklist is in Task 9.
- A dark translucent rounded rectangle about 318×110 appears in the top-right, 16pt below the menu bar, at about 50% opacity.
- Hovering brings it to full strength; moving away fades it back.
- Dragging the panel moves it. After `pkill -x ClaudePanel; open ~/Applications/Claude\ Panel.app`, it reappears where you left it.
- Right-click shows Reset position, Launch at login (ticked) and Quit Claude Panel. Reset position moves it back to the top right. Quit quits.

- [ ] **Step 16: Commit**

```bash
git add Resources build.sh Sources/ClaudePanel
git commit -m "Add app shell: floating panel, position, fade, menu, login item, build script

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: Button grid, editor popover, icon and colour pickers

**Files:**
- Modify: `Sources/ClaudePanel/PanelCoordinator.swift` (add the editor popover methods)
- Replace: `Sources/ClaudePanel/Views/PanelRootView.swift`
- Create: `Sources/ClaudePanel/Views/ButtonGridView.swift`, `ButtonCircleView.swift`, `PlusSlotView.swift`, `ErrorStateView.swift`, `ButtonEditorView.swift`, `IconPickerView.swift`, `ColorSwatchesView.swift`, `Color+Hex.swift`

The editor is an AppKit `NSPopover` with `behavior = .applicationDefined`, not a SwiftUI `.popover`. SwiftUI popovers are transient: they close when the system colour panel or the folder picker opens, which would lose the edit. The popover is anchored to the slot's circle through `PanelController.anchorRect(forSlot:)`.

- [ ] **Step 1: Add the editor methods to `PanelCoordinator`**

In `Sources/ClaudePanel/PanelCoordinator.swift`, add `import SwiftUI` below `import PanelCore`. Add this stored property under `@Published var editorOpen = false`:

```swift
    private var popover: NSPopover?
```

Then add these two methods above `func duplicate(_ button: PanelButton)`:

```swift
    /// Opens the add/edit popover anchored to the circle in slot `slotIndex`.
    func showEditor(existing: PanelButton?, slotIndex: Int) {
        closeEditor()
        guard let controller else { return }
        let editor = ButtonEditorView(existing: existing, onClose: { [weak self] in self?.closeEditor() })
            .environmentObject(model)
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: editor)
        NSApp.activate()
        editorOpen = true
        popover.show(relativeTo: controller.anchorRect(forSlot: slotIndex), of: controller.anchorView, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        self.popover = popover
    }

    func closeEditor() {
        popover?.close()
        popover = nil
        editorOpen = false
    }
```

- [ ] **Step 2: Write `Sources/ClaudePanel/Views/Color+Hex.swift`**

```swift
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
```

- [ ] **Step 3: Replace `Sources/ClaudePanel/Views/PanelRootView.swift`**

```swift
import PanelCore
import SwiftUI

struct PanelRootView: View {
    @EnvironmentObject private var model: PanelModel
    @EnvironmentObject private var coordinator: PanelCoordinator

    var body: some View {
        ZStack(alignment: .topLeading) {
            WindowDragHandle(makeMenu: { coordinator.makeBackgroundMenu() })
            Group {
                switch model.state {
                case .ready(let buttons):
                    ButtonGridView(buttons: buttons)
                case .error(let message):
                    ErrorStateView(path: model.filePath, message: message)
                }
            }
            .padding(PanelLayout.padding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
```

- [ ] **Step 4: Write `Sources/ClaudePanel/Views/ErrorStateView.swift`**

```swift
import PanelCore
import SwiftUI

struct ErrorStateView: View {
    let path: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Couldn't read buttons.json", systemImage: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.red)
            Text(path)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(width: PanelLayout.gridWidth, alignment: .leading)
    }
}
```

- [ ] **Step 5: Write `Sources/ClaudePanel/Views/ButtonGridView.swift`**

```swift
import PanelCore
import SwiftUI

struct ButtonGridView: View {
    let buttons: [PanelButton]
    @EnvironmentObject private var coordinator: PanelCoordinator

    private let columns = Array(
        repeating: GridItem(.fixed(PanelLayout.slotWidth), spacing: PanelLayout.columnSpacing),
        count: PanelLayout.columns
    )

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: PanelLayout.rowSpacing) {
            ForEach(Array(buttons.enumerated()), id: \.element.id) { index, button in
                ButtonCircleView(button: button, index: index)
                    .draggable(button.id.uuidString)
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                        coordinator.move(id: id, to: index)
                        return true
                    }
            }
            PlusSlotView(index: buttons.count)
        }
        .frame(width: PanelLayout.gridWidth, alignment: .leading)
    }
}
```

- [ ] **Step 6: Write `Sources/ClaudePanel/Views/ButtonCircleView.swift`**

```swift
import PanelCore
import SwiftUI

struct ButtonCircleView: View {
    enum Flash: Equatable {
        case none
        case pressed
        case failed(label: String, detail: String)
    }

    let button: PanelButton
    let index: Int
    @EnvironmentObject private var coordinator: PanelCoordinator
    @State private var flash: Flash = .none

    var body: some View {
        VStack(spacing: PanelLayout.labelGap) {
            ZStack {
                Circle().fill(Color.black.opacity(0.25))
                Circle().strokeBorder(ringColor, lineWidth: 4)
                Image(systemName: button.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: PanelLayout.circleDiameter, height: PanelLayout.circleDiameter)
            .contentShape(Circle())
            .onTapGesture { press() }

            Text(labelText)
                .font(.system(size: 11))
                .foregroundStyle(labelColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: PanelLayout.slotWidth, height: PanelLayout.labelHeight)
        }
        .help(helpText)
        .contextMenu {
            Button("Edit…") { coordinator.showEditor(existing: button, slotIndex: index) }
            Button("Duplicate") { coordinator.duplicate(button) }
            Divider()
            Button("Delete…") { coordinator.confirmDelete(button) }
        }
    }

    private var ringColor: Color {
        switch flash {
        case .none: return Color(hex: button.ringColor)
        case .pressed: return .white
        case .failed: return .red
        }
    }

    private var labelText: String {
        if case .failed(let label, _) = flash { return label }
        return button.name
    }

    private var labelColor: Color {
        if case .failed = flash { return .red }
        return .white
    }

    private var helpText: String {
        if case .failed(_, let detail) = flash { return detail }
        let firstLine = button.prompt.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return "\(button.name)\n\(firstLine)"
    }

    private func press() {
        flash = .pressed
        coordinator.run(button) { outcome in
            switch outcome {
            case .opened:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if flash == .pressed { flash = .none }
                }
            case .failed(let label, let detail):
                let failure = Flash.failed(label: label, detail: detail)
                flash = failure
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if flash == failure { flash = .none }
                }
            }
        }
    }
}
```

- [ ] **Step 7: Write `Sources/ClaudePanel/Views/PlusSlotView.swift`**

```swift
import PanelCore
import SwiftUI

struct PlusSlotView: View {
    let index: Int
    @EnvironmentObject private var coordinator: PanelCoordinator

    var body: some View {
        VStack(spacing: PanelLayout.labelGap) {
            ZStack {
                Circle().strokeBorder(style: StrokeStyle(lineWidth: 3, dash: [5, 4]))
                Image(systemName: "plus").font(.system(size: 20, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.6))
            .frame(width: PanelLayout.circleDiameter, height: PanelLayout.circleDiameter)
            .contentShape(Circle())
            .onTapGesture { coordinator.showEditor(existing: nil, slotIndex: index) }

            Color.clear.frame(width: PanelLayout.slotWidth, height: PanelLayout.labelHeight)
        }
        .help("Add a button")
    }
}
```

- [ ] **Step 8: Write `Sources/ClaudePanel/Views/IconPickerView.swift`**

```swift
import SwiftUI

struct IconPickerView: View {
    @Binding var icon: String

    static let curated = [
        "play.fill", "envelope", "tray.full", "paperplane", "bell", "calendar", "clock",
        "chart.bar", "chart.line.uptrend.xyaxis", "tablecells", "dollarsign.circle", "creditcard",
        "person", "person.2", "building.2", "cross.case", "stethoscope", "heart.text.square",
        "doc.text", "doc.richtext", "folder", "arrow.down.doc", "checklist", "list.bullet",
        "square.and.pencil", "pencil", "text.bubble", "bubble.left.and.bubble.right", "phone",
        "video", "mic", "waveform", "magnifyingglass", "link", "bolt", "sparkles", "star",
        "flag", "target", "lightbulb", "arrow.clockwise", "gearshape",
    ]

    private let columns = Array(repeating: GridItem(.fixed(28), spacing: 4), count: 9)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                ForEach(Self.curated, id: \.self) { name in
                    Image(systemName: name)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(icon == name ? Color.accentColor.opacity(0.35) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { icon = name }
                        .help(name)
                }
            }
            TextField("Any SF Symbol name", text: $icon)
        }
    }
}
```

- [ ] **Step 9: Write `Sources/ClaudePanel/Views/ColorSwatchesView.swift`**

```swift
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
                guard let srgb = NSColor(newColor).usingColorSpace(.sRGB) else { return }
                hex = ColorHex.format(
                    r: Double(srgb.redComponent),
                    g: Double(srgb.greenComponent),
                    b: Double(srgb.blueComponent)
                )
            }
        )
    }
}
```

- [ ] **Step 10: Write `Sources/ClaudePanel/Views/ButtonEditorView.swift`**

```swift
import AppKit
import PanelCore
import SwiftUI

struct ButtonEditorView: View {
    let existing: PanelButton?
    let onClose: () -> Void
    @EnvironmentObject private var model: PanelModel

    @State private var name: String
    @State private var prompt: String
    @State private var icon: String
    @State private var ringColor: String
    @State private var folder: String
    @State private var attempted = false
    @State private var saveError: String?

    init(existing: PanelButton?, onClose: @escaping () -> Void) {
        self.existing = existing
        self.onClose = onClose
        let start = existing ?? PanelButton(name: "", prompt: "")
        _name = State(initialValue: start.name)
        _prompt = State(initialValue: start.prompt)
        _icon = State(initialValue: start.icon)
        _ringColor = State(initialValue: start.ringColor)
        _folder = State(initialValue: start.folder)
    }

    private var validation: ValidationResult {
        ButtonValidator.validate(
            name: name, prompt: prompt, icon: icon, ringColor: ringColor, folder: folder,
            iconExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil },
            folderExists: { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
        )
    }

    var body: some View {
        let result = validation
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "New button" : "Edit button").font(.headline)

            field("Name", error: attempted ? result.nameError : nil) {
                TextField("Inbox triage", text: $name)
            }

            field("Prompt", error: attempted ? result.promptError : nil) {
                TextEditor(text: $prompt)
                    .font(.body)
                    .frame(height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
            }
            if result.slashNote {
                note("Links can't run slash commands: the Claude app turns / into plain text. Write it as \"Run the daily-inbox-triage skill\" instead.")
            }
            if result.overCapNote {
                note("This prompt is over \(LinkBuilder.promptCap) characters, so the Claude app will cut it short.")
            }

            field("Icon", error: attempted ? result.iconError : nil) {
                IconPickerView(icon: $icon)
            }

            field("Ring colour", error: attempted ? result.colorError : nil) {
                ColorSwatchesView(hex: $ringColor)
            }

            field("Folder", error: attempted ? result.folderError : nil) {
                HStack {
                    Text(folder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose…") { chooseFolder() }
                }
            }

            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save(result) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    @ViewBuilder
    private func field<Content: View>(_ label: String, error: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save(_ result: ValidationResult) {
        attempted = true
        guard result.isValid else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedIcon = icon.trimmingCharacters(in: .whitespaces)
        let ok: Bool
        if var button = existing {
            button.name = trimmedName
            button.prompt = prompt
            button.icon = trimmedIcon
            button.ringColor = ringColor
            button.folder = folder
            ok = model.update(button)
        } else {
            ok = model.add(PanelButton(name: trimmedName, prompt: prompt, icon: trimmedIcon, ringColor: ringColor, folder: folder))
        }
        if ok {
            onClose()
        } else {
            saveError = model.lastSaveError ?? "Couldn't save."
        }
    }

    private func chooseFolder() {
        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false
        openPanel.allowsMultipleSelection = false
        openPanel.directoryURL = URL(fileURLWithPath: folder)
        if openPanel.runModal() == .OK, let url = openPanel.url {
            folder = url.path
        }
    }
}
```

- [ ] **Step 11: Build and fix compile errors**

Run: `swift build 2>&1 | grep -E "error" | head -20`
Expected: no `error:` lines. If the compiler can't type-check `ButtonEditorView.body` in time, extract the folder `HStack` into a `private var folderRow: some View` property. Don't change behaviour.

- [ ] **Step 12: Build, install and launch**

Run: `./build.sh 2>&1 | tail -3`
Expected: all tests pass, then `Installed and launched: ...`.

- [ ] **Step 13: Quick manual check**

Check each of these on screen:
- The panel shows one dashed plus circle in slot 1.
- Clicking the plus opens the popover below it.
- Pressing Save with everything empty shows "Enter a name" and "Enter a prompt" in red.
- Fill in Name `Test`, Prompt `Reply with OK`, pick the green swatch, then Save. A green-ringed play button labelled "Test" appears, and the plus moves to slot 2.
- Opening "Custom" colour and "Choose…" folder doesn't close the popover.

- [ ] **Step 14: Commit**

```bash
git add Sources/ClaudePanel
git commit -m "Add button grid, editor popover, icon and colour pickers

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: Full manual checklist and record results

**Files:**
- Modify: `README.md`

This is a checklist for the user and the implementer to run together, because several items need a human at the Mac (Zoom/Meet, login, display unplug). Record each outcome. Don't skip an item silently: if it can't be run now, write "not yet checked" against it.

- [ ] **Step 1: Run the checklist**

| # | Check | Expected |
|---|---|---|
| 1 | Fresh state: `pkill -x ClaudePanel; mv ~/Library/Application\ Support/Claude\ Panel ~/Library/Application\ Support/Claude\ Panel.bak 2>/dev/null; defaults delete com.kaimarinko.claudepanel; open ~/Applications/Claude\ Panel.app` | One-row panel with the plus in slot 1, in the top right |
| 2 | Hover in and out | Fades between about 50% and 100% over about 0.2s |
| 3 | Add 3 buttons, then a 4th | The panel stays 1 row through 3 buttons; the 4th adds row 2 and the top edge doesn't move |
| 4 | Press a button with prompt `Reply with OK`, folder `~/Desktop/Claude` | The Claude app comes forward with a new Code session prefilled with `Reply with OK` in Desktop/Claude. Don't press Enter; discard it. |
| 5 | Prompt `/context` | The editor shows the orange slash note. Pressing it prefills `／context`. |
| 6 | Edit a button's folder to a temp folder, then `rmdir` that folder and press | The ring goes red, the label says "Folder missing", and the tooltip names the folder. No session opens. |
| 7 | Right-click a button: Duplicate, Edit…, Delete… | The copy appears after the original; the edit saves; delete asks first, then removes |
| 8 | Drag button 1 onto slot 3 | Order becomes 2, 3, 1, … and survives a relaunch |
| 9 | Drag empty space | The panel moves; position survives a relaunch |
| 10 | Move the panel onto an external display, then unplug it | The panel returns to the top right of the main display |
| 11 | Corrupt file: quit, `echo '{ broken' > ~/Library/Application\ Support/Claude\ Panel/buttons.json`, relaunch | Red "Couldn't read buttons.json" state with the path. Clicking around never changes the file (`cat` it to confirm). Restore from the `.bak` afterwards. |
| 12 | Screen share in Zoom or Meet (share the whole screen) | Record whether the panel is visible to the other side |
| 13 | Log out and back in | The panel launches. Record `LoginItem.activeRoute` by checking System Settings → General → Login Items ("Claude Panel" listed = SMAppService) or `ls ~/Library/LaunchAgents/com.kaimarinko.claudepanel.plist` (present = LaunchAgent) |
| 14 | Prompt cap: `open "claude://code/new?q=$(python3 -c 'print("a"*14336+"END")')&folder=%2FUsers%2Fkaimarinko%2FDesktop%2FClaude"` | The prefilled prompt ends in `a` with no `END`, which confirms the 14,336 cap. Discard the session. |
| 15 | Restore real data: `rm -rf ~/Library/Application\ Support/Claude\ Panel && mv ~/Library/Application\ Support/Claude\ Panel.bak ~/Library/Application\ Support/Claude\ Panel 2>/dev/null` | Only if a `.bak` was made in check 1 |

- [ ] **Step 2: Write the results into `README.md`**

Replace `README.md` with the following. Fill each **Result** line with what was observed in Step 1, as a full sentence.

```markdown
# Claude Panel

A floating macOS panel of buttons. Each button opens a new Claude Code session in the
Claude desktop app with a saved prompt filled in, ready to send.

## Build and install

    ./build.sh

This runs the tests, builds a release binary, signs it locally (ad hoc), installs it to
`~/Applications/Claude Panel.app` and launches it. No Xcode is needed; Command Line Tools
are enough. Tests use Swift Testing, because XCTest isn't available without Xcode.

## Using it

- Click the plus to add a button: name, prompt, icon, ring colour, folder.
- Click a button to open a prefilled Claude Code session, then press Enter in Claude.
- Right-click a button for Edit, Duplicate and Delete. Drag buttons to reorder them.
- Drag empty space to move the panel. Right-click empty space for Reset position, Launch at
  login and Quit.

## Where things live

- Buttons: `~/Library/Application Support/Claude Panel/buttons.json`
- Previous version (one step back): `buttons.previous.json` in the same folder
- Position: `defaults read com.kaimarinko.claudepanel`

## Limits (by design of the Claude app's link)

- The prompt is prefilled, not sent; you press Enter.
- A leading `/` is turned into `／`, so slash commands don't run. Write "Run the X skill".
- Prompts are cut at 14,336 UTF-16 characters.

## Verified behaviour (24/11/2026 build)

- Screen sharing: **Result:**
- Launch at login route: **Result:**
- Prompt cap: **Result:**
- Display unplug: **Result:**
```

- [ ] **Step 3: Commit and push**

```bash
git add README.md
git commit -m "Record manual verification results

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git push
```

---

### Task 10: Close out

- [ ] **Step 1: Mark the spec's open items as resolved**

In `docs/superpowers/specs/2026-11-24-claude-panel-design.md`, change `Status:` to `implemented`. Under "Open items to resolve during the build", put the outcome after each bullet, using the same wording as the README "Verified behaviour" results.

- [ ] **Step 2: Update the deep-link memory note**

In `/Users/kaimarinko/.claude/projects/-Users-kaimarinko-Desktop-Claude/memory/reference_claude_desktop_deeplink.md`, replace "The prompt is truncated at an app-defined cap." with the cap result from Task 9 check 14. Then add this line:
`Used by Claude Panel (private repo Kaimarinko/claude-panel, local at ~/Desktop/Claude/Tools/claude-panel).`

- [ ] **Step 3: Commit and push**

```bash
git add docs
git commit -m "Mark spec implemented with verified outcomes

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git push
```
