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
