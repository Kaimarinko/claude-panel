import Testing
@testable import PanelCore

struct CLILocatorTests {
    @Test func parsesVersions() {
        #expect(CLILocator.versionParts("2.1.331") == [2, 1, 331])
        #expect(CLILocator.versionParts("v24.14.1") == [24, 14, 1])
        #expect(CLILocator.versionParts("auto-update-state.json") == nil)
        #expect(CLILocator.versionParts("1..2") == nil)
        #expect(CLILocator.versionParts("") == nil)
    }

    @Test func comparesNumericallyNotAlphabetically() {
        #expect(CLILocator.newest(["2.1.81", "2.1.331", "2.1.99"]) == "2.1.331")
        #expect(CLILocator.newest(["v22.3.0", "v24.14.1", "v9.9.9"]) == "v24.14.1")
    }

    @Test func ignoresNonVersionEntries() {
        #expect(CLILocator.newest(["2.1.331", "auto-update-candidate.json", "auto-update-state.json"]) == "2.1.331")
        #expect(CLILocator.newest(["latest", ".DS_Store"]) == nil)
        #expect(CLILocator.newest([]) == nil)
    }

    @Test func missingTrailingPartsCountAsZero() {
        #expect(CLILocator.newest(["2.1", "2.1.0"]) == "2.1")
        #expect(CLILocator.newest(["2.1", "2.1.1"]) == "2.1.1")
    }

    @Test func versionPartsAreAsciiDigitsWithoutOverflow() {
        #expect(CLILocator.versionParts("99999999999999999999") == nil)
        #expect(CLILocator.versionParts("+1.2") == nil)
        #expect(CLILocator.versionParts("\u{0663}.1") == nil)
        #expect(CLILocator.newest(["2.1.1", "99999999999999999999"]) == "2.1.1")
    }
}
