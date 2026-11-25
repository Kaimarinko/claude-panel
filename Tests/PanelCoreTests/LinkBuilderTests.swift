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

    @Test func nilFolderLeavesOutTheFolderParameter() throws {
        let url = try #require(LinkBuilder.url(prompt: "hello world", folder: nil))
        #expect(url.absoluteString == "claude://code/new?q=hello%20world")
        #expect(!url.absoluteString.contains("&folder"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items == [URLQueryItem(name: "q", value: "hello world")])
    }

    @Test func linkFolderIsNilForTheDefaultInAnySpelling() {
        let d = "/Users/k/Desktop/Claude"
        #expect(LinkBuilder.linkFolder(for: d, defaultFolder: d) == nil)
        #expect(LinkBuilder.linkFolder(for: d + "/", defaultFolder: d) == nil)
        #expect(LinkBuilder.linkFolder(for: "/Users/k/Desktop/./Claude", defaultFolder: d) == nil)
        #expect(LinkBuilder.linkFolder(for: "/Users/k//Desktop/Claude", defaultFolder: d) == nil)
        #expect(LinkBuilder.linkFolder(for: d, defaultFolder: d + "/") == nil)
        #expect(LinkBuilder.linkFolder(for: PanelButton.defaultFolder) == nil)
    }

    @Test func linkFolderKeepsAnyOtherFolder() {
        let d = "/Users/k/Desktop/Claude"
        #expect(LinkBuilder.linkFolder(for: "/Users/k/Desktop", defaultFolder: d) == "/Users/k/Desktop")
        #expect(LinkBuilder.linkFolder(for: d + "/Key Accounts", defaultFolder: d) == d + "/Key Accounts")
        #expect(LinkBuilder.linkFolder(for: d + "x", defaultFolder: d) == d + "x")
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

    @Test func resumeURLForASessionId() {
        #expect(LinkBuilder.resumeURL(sessionId: "79e0d2b4-a819-4823-afda-04cf44c187a3")?.absoluteString
                == "claude://resume?session=79e0d2b4-a819-4823-afda-04cf44c187a3")
    }

    @Test func resumeURLRefusesAnythingButAUUID() {
        #expect(LinkBuilder.resumeURL(sessionId: "abc&x=1") == nil)
        #expect(LinkBuilder.resumeURL(sessionId: "") == nil)
    }

    @Test func resumeURLLowercasesAnUppercaseUUID() {
        #expect(LinkBuilder.resumeURL(sessionId: "79E0D2B4-A819-4823-AFDA-04CF44C187A3")?.absoluteString
                == "claude://resume?session=79e0d2b4-a819-4823-afda-04cf44c187a3")
    }

    @Test func resumeURLRefusesATrailingNewline() {
        #expect(LinkBuilder.resumeURL(sessionId: "79e0d2b4-a819-4823-afda-04cf44c187a3\n") == nil)
    }
}
