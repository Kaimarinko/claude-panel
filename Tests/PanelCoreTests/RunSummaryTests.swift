import Testing
@testable import PanelCore

struct RunSummaryTests {
    @Test func bodyIsTheFirstTwoNonEmptyLines() {
        let text = "\n## **Granola meetings:** 5\n\n- 23 Nov: Catch up\n- 24 Nov: Weekly\n"
        #expect(RunSummary.body(resultText: text, blockedCount: 0, connectorsNotReady: false)
                == "Granola meetings: 5\n- 23 Nov: Catch up")
    }

    @Test func bodyAddsBlockedCountAndNotReadyNote() {
        #expect(RunSummary.body(resultText: "Done", blockedCount: 1, connectorsNotReady: false)
                == "Done\n1 tool blocked (read-only)")
        #expect(RunSummary.body(resultText: "Done", blockedCount: 2, connectorsNotReady: true)
                == "Done\n2 tools blocked (read-only)\nSome connectors weren't ready")
    }

    @Test func emptyAnswerSaysSo() {
        #expect(RunSummary.body(resultText: "  \n", blockedCount: 0, connectorsNotReady: false) == "Finished with no answer.")
    }

    @Test func longLinesAreCut() {
        let line = String(repeating: "a", count: 300)
        let body = RunSummary.body(resultText: line, blockedCount: 0, connectorsNotReady: false)
        #expect(body.count == RunSummary.maxLineLength)
        #expect(body.hasSuffix("…"))
    }

    @Test func knownFailuresGetPlainReasons() {
        #expect(RunSummary.failureReason(resultText: "API Error: 400 {\"error_code\":\"claude_code_version_too_old\"}", isError: true)
                == "Claude command line too old: update the Claude app")
        #expect(RunSummary.failureReason(resultText: "Not logged in · Please run /login", isError: true)
                == "Not signed in: run claude auth login")
        #expect(RunSummary.failureReason(resultText: "Something broke\nmore", isError: true) == "Run failed: Something broke")
        #expect(RunSummary.failureReason(resultText: "", isError: true) == "Run failed")
    }

    @Test func successfulAnswersMentioningTheseWordsAreNotFailures() {
        #expect(RunSummary.failureReason(resultText: "Slack says: Not logged in users can't see it", isError: false) == nil)
        #expect(RunSummary.failureReason(resultText: "5 meetings", isError: false) == nil)
    }

    @Test func logLineIsTabSeparatedAndOneLine() {
        let line = RunSummary.logLine(timestamp: "2026-11-25T10:00:00Z", buttonName: "Inbox\tcount\nnow",
                                      sessionId: nil, outcome: "finished", seconds: 27, deniedTools: ["Bash", "Write"])
        #expect(line == "2026-11-25T10:00:00Z\tInbox count now\t-\tfinished\t27s\tblocked=Bash,Write")
    }

    @Test func notLoggedInNeedsAnErrorOrALoginHint() {
        #expect(RunSummary.failureReason(resultText: "Not logged in users can't see it", isError: false) == nil)
        #expect(RunSummary.failureReason(resultText: "Not logged in · Please run /login", isError: false)
                == "Not signed in: run claude auth login")
    }

    @Test func versionTooOldIsFoundAfterTrimming() {
        #expect(RunSummary.failureReason(resultText: "\n  API Error: 400 claude_code_version_too_old", isError: false)
                == "Claude command line too old: update the Claude app")
    }

    @Test func logLineSanitisesEveryField() {
        let line = RunSummary.logLine(timestamp: "t\ts", buttonName: "n", sessionId: "s\nid",
                                      outcome: "fin\tished\nx", seconds: 1, deniedTools: ["Ba\tsh,x", "W\nrite"])
        #expect(!line.contains("\n"))
        #expect(line.split(separator: "\t", omittingEmptySubsequences: false).count == 6)
        #expect(line.hasSuffix("blocked=Ba shx,W rite"))
    }

    @Test func hashWithoutASpaceIsNotAHeading() {
        #expect(RunSummary.body(resultText: "#1 priority", blockedCount: 0, connectorsNotReady: false) == "#1 priority")
    }

    @Test func punctuationOnlyLinesAreSkipped() {
        #expect(RunSummary.body(resultText: "```\n---\nReal line\nSecond", blockedCount: 0, connectorsNotReady: false)
                == "Real line\nSecond")
    }
}
