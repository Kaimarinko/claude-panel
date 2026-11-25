import Foundation
import Testing
@testable import PanelCore

struct StreamProtocolTests {
    static let initLine = ##"{"type":"system","subtype":"init","session_id":"9a5131e1-f32c-4cf1-91c3-f630921c3c29","cwd":"/Users/kaimarinko/Desktop/Claude","model":"claude-opus-5-5","permissionMode":"default","tools":["Read","Glob","Grep","ToolSearch","Skill","TodoWrite","mcp__metabase-mcp__search"]}"##
    static let hookLine = ##"{"type":"system","subtype":"hook_started","hook_name":"SessionStart:startup","session_id":"9a5131e1-f32c-4cf1-91c3-f630921c3c29"}"##
    static let granolaRequest = ##"{"type":"control_request","request_id":"ce659aaa-be5c-4247-b832-692a56e8adf9","request":{"subtype":"can_use_tool","tool_name":"mcp__claude_ai_Granola__search_meetings","display_name":"Search Meetings","input":{"from_date":"2026-11-22","to_date":"2026-11-25","attended_only":true,"limit":100},"decision_reason":"Your organization requires approval for this tool","tool_use_id":"toolu_011wiCkynrSdrnT2o6mqbTd5"}}"##
    static let readRequest = ##"{"type":"control_request","request_id":"r2","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":"/etc/hosts"}}}"##
    static let globRequest = ##"{"type":"control_request","request_id":"r3","request":{"subtype":"can_use_tool","tool_name":"Glob","input":{"pattern":"**/*.md","path":"/tmp/x"}}}"##
    static let badPathRequest = ##"{"type":"control_request","request_id":"r4","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":42}}}"##
    static let otherRequest = ##"{"type":"control_request","request_id":"r5","request":{"subtype":"hook_callback"}}"##
    static let statusResponse = ##"{"type":"control_response","response":{"subtype":"success","request_id":"panel-status-1","response":{"mcpServers":[{"name":"metabase-mcp","status":"connected"},{"name":"claude.ai Granola","status":"pending"},{"name":"claude.ai Asana","status":"needs-auth"}]}}}"##
    static let resultLine = ##"{"type":"result","subtype":"success","is_error":false,"result":"5 meetings\nDONE","session_id":"79e0d2b4-a819-4823-afda-04cf44c187a3","permission_denials":[{"tool_name":"Bash","tool_use_id":"toolu_1","tool_input":{"command":"touch x"}}]}"##
    static let errorResult = ##"{"type":"result","subtype":"success","is_error":true,"result":"API Error: 400 claude_code_version_too_old","session_id":"d9eacd88-5fb4-4d12-b45b-9fd4f38ae851","permission_denials":[]}"##

    @Test func parsesInit() {
        #expect(StreamProtocol.parse(Self.initLine) == .initialized(
            sessionId: "9a5131e1-f32c-4cf1-91c3-f630921c3c29", permissionMode: "default",
            tools: ["Read", "Glob", "Grep", "ToolSearch", "Skill", "TodoWrite", "mcp__metabase-mcp__search"]))
    }

    @Test func assistantMessageIsFlagged() {
        let line = ##"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"hi"}]},"session_id":"s1"}"##
        #expect(StreamProtocol.parse(line) == .assistant)
    }

    @Test func initWithoutModeOrToolsParsesAsNilAndEmpty() {
        let line = ##"{"type":"system","subtype":"init","session_id":"s1"}"##
        #expect(StreamProtocol.parse(line) == .initialized(sessionId: "s1", permissionMode: nil, tools: []))
    }

    @Test func initWithNonStringToolsParsesAsEmpty() {
        // Fails closed: the runner's tripwire treats an empty tool list as unexpected.
        let line = ##"{"type":"system","subtype":"init","session_id":"s1","permissionMode":"default","tools":["Read",7]}"##
        #expect(StreamProtocol.parse(line) == .initialized(sessionId: "s1", permissionMode: "default", tools: []))
    }

    @Test func parsesAConnectorToolRequest() {
        guard case .toolRequest(let id, let name, let inputJSON, let paths) = StreamProtocol.parse(Self.granolaRequest) else {
            Issue.record("not a tool request"); return
        }
        #expect(id == "ce659aaa-be5c-4247-b832-692a56e8adf9")
        #expect(name == "mcp__claude_ai_Granola__search_meetings")
        #expect(paths == [])
        let input = try? JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any]
        #expect(input?["from_date"] as? String == "2026-11-22")
        #expect(input?["attended_only"] as? Bool == true)
    }

    @Test func extractsPathInputs() {
        guard case .toolRequest(_, _, _, let readPaths) = StreamProtocol.parse(Self.readRequest),
              case .toolRequest(_, _, _, let globPaths) = StreamProtocol.parse(Self.globRequest),
              case .toolRequest(_, _, _, let badPaths) = StreamProtocol.parse(Self.badPathRequest) else {
            Issue.record("not tool requests"); return
        }
        #expect(readPaths == ["/etc/hosts"])
        #expect(globPaths == ["/tmp/x", "/tmp/x/**/*.md"])
        #expect(badPaths == nil)
    }

    @Test func globPatternWithoutPathOrAbsoluteIsKeptAsIs() {
        let noPath = ##"{"type":"control_request","request_id":"g1","request":{"subtype":"can_use_tool","tool_name":"Glob","input":{"pattern":"**/*.md"}}}"##
        let absolute = ##"{"type":"control_request","request_id":"g2","request":{"subtype":"can_use_tool","tool_name":"Glob","input":{"pattern":"/etc/*","path":"/tmp/x"}}}"##
        guard case .toolRequest(_, _, _, let a) = StreamProtocol.parse(noPath),
              case .toolRequest(_, _, _, let b) = StreamProtocol.parse(absolute) else { Issue.record("not tool requests"); return }
        #expect(a == ["**/*.md"])
        #expect(b == ["/tmp/x", "/etc/*"])
    }

    @Test func unknownKeyOnAFileToolIsRefused() {
        let line = ##"{"type":"control_request","request_id":"u1","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":"/tmp/a","follow":"/etc"}}}"##
        guard case .toolRequest(_, _, _, let paths) = StreamProtocol.parse(line) else { Issue.record("not a tool request"); return }
        #expect(paths == nil)
    }

    @Test func connectorToolsKeepAnyKeys() {
        let line = ##"{"type":"control_request","request_id":"c1","request":{"subtype":"can_use_tool","tool_name":"mcp__claude_ai_Granola__search_meetings","input":{"path":42,"x":1}}}"##
        guard case .toolRequest(_, _, _, let paths) = StreamProtocol.parse(line) else { Issue.record("not a tool request"); return }
        #expect(paths == [])
    }

    static let aliasCases: [(String, String)] = [
        ("Read", ##"{"path":"/etc/passwd"}"##),
        ("Read", ##"{"filePath":"/etc/passwd"}"##),
        ("Glob", ##"{"pattern":"*","directory":"/etc"}"##),
        ("Grep", ##"{"pattern":"x","directory":"/etc"}"##),
        ("Grep", ##"{"pattern":"x","include":"*"}"##),
        ("Grep", ##"{"pattern":"x","path":"/tmp","bogus":1}"##),
        ("Read", ##"{}"##),
        ("Glob", ##"{"path":"/tmp"}"##),
        ("Glob", ##"{"pattern":5}"##),
        ("Grep", ##"{"path":"/tmp"}"##),
    ]

    @Test(arguments: aliasCases) func aliasesAndMissingKeysAreRefused(_ tool: String, _ input: String) {
        let line = ##"{"type":"control_request","request_id":"a1","request":{"subtype":"can_use_tool","tool_name":"\##(tool)","input":\##(input)}}"##
        guard case .toolRequest(_, _, _, let paths) = StreamProtocol.parse(line) else { Issue.record("not a tool request"); return }
        #expect(paths == nil)
    }

    @Test func toolRequestInputRoundTripsThroughAllow() {
        let line = ##"{"type":"control_request","request_id":"t1","request":{"subtype":"can_use_tool","tool_name":"mcp__x__get_y","input":{"f":0.1,"n":null,"o":{"a":[1,2,{"b":false}]},"-n":true,"s":"é😀\u2028 end"}}}"##
        guard case .toolRequest(_, _, let inputJSON, _) = StreamProtocol.parse(line),
              let original = try? JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any] else {
            Issue.record("not a tool request"); return
        }
        let out = StreamProtocol.allow(requestId: "t1", inputJSON: inputJSON)
        guard let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
              let body = (obj["response"] as? [String: Any])?["response"] as? [String: Any],
              let updated = body["updatedInput"] as? [String: Any] else { Issue.record("bad allow output"); return }
        let a = try? JSONSerialization.data(withJSONObject: original, options: [.sortedKeys])
        let b = try? JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys])
        #expect(a != nil)
        #expect(a == b)
        #expect((original["s"] as? String)?.contains("é😀") == true)
        #expect(original["f"] as? Double == 0.1)
    }

    @Test func unreadableControlRequestsStillGetAnId() {
        let surrogate = ##"{"type":"control_request","request_id":"s1","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":"\ud800"}}}"##
        #expect(StreamProtocol.parse(surrogate) == .otherControlRequest(requestId: "s1"))
        let numeric = ##"{"type":"control_request","request_id":7,"request":{"subtype":"can_use_tool","tool_name":"Read","input":{}}}"##
        #expect(StreamProtocol.parse(numeric) == .other)
        let noRequest = ##"{"type":"control_request","request_id":"n1"}"##
        #expect(StreamProtocol.parse(noRequest) == .otherControlRequest(requestId: "n1"))
        let broken = ##"{"type":"control_request","request_id": "b1", "request":{"#"##
        #expect(StreamProtocol.parse(broken) == .otherControlRequest(requestId: "b1"))
    }

    @Test func canUseToolWithoutNameIsOtherControlRequest() {
        let line = ##"{"type":"control_request","request_id":"m1","request":{"subtype":"can_use_tool","input":{}}}"##
        #expect(StreamProtocol.parse(line) == .otherControlRequest(requestId: "m1"))
    }

    @Test func allowWithUnreadableInputDenies() {
        for bad in ["[1]", "not json"] {
            let out = StreamProtocol.allow(requestId: "d1", inputJSON: bad)
            let body = ((try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])?["response"] as? [String: Any])?["response"] as? [String: Any]
            #expect(body?["behavior"] as? String == "deny")
            #expect(body?["message"] as? String == "Claude Panel couldn't read this tool's input")
        }
    }

    @Test func otherControlRequestsAreFlagged() {
        #expect(StreamProtocol.parse(Self.otherRequest) == .otherControlRequest(requestId: "r5"))
    }

    @Test func parsesConnectorStatus() {
        #expect(StreamProtocol.parse(Self.statusResponse) == .mcpStatus(requestId: "panel-status-1", pending: 1, total: 3))
    }

    @Test func parsesResults() {
        #expect(StreamProtocol.parse(Self.resultLine) == .result(text: "5 meetings\nDONE", isError: false,
                                                                 sessionId: "79e0d2b4-a819-4823-afda-04cf44c187a3", deniedTools: ["Bash"]))
        #expect(StreamProtocol.parse(Self.errorResult) == .result(text: "API Error: 400 claude_code_version_too_old", isError: true,
                                                                  sessionId: "d9eacd88-5fb4-4d12-b45b-9fd4f38ae851", deniedTools: []))
    }

    @Test func ignoresEverythingElse() {
        #expect(StreamProtocol.parse(Self.hookLine) == .other)
        #expect(StreamProtocol.parse("not json") == .other)
        #expect(StreamProtocol.parse("") == .other)
        #expect(StreamProtocol.parse(##"{"type":"user","message":{}}"##) == .other)
    }

    private func object(_ line: String) -> [String: Any]? {
        #expect(line.hasSuffix("\n"))
        #expect(line.dropLast().contains("\n") == false)
        return try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }

    @Test func encodesAStatusRequest() {
        let o = object(StreamProtocol.statusRequest(id: "panel-status-7"))
        #expect(o?["type"] as? String == "control_request")
        #expect(o?["request_id"] as? String == "panel-status-7")
        #expect((o?["request"] as? [String: Any])?["subtype"] as? String == "mcp_status")
    }

    @Test func encodesAUserMessageOnOneLine() {
        let prompt = "Line one\n\"quoted\" / slash"
        let o = object(StreamProtocol.userMessage(prompt))
        let message = o?["message"] as? [String: Any]
        #expect(o?["type"] as? String == "user")
        #expect(message?["role"] as? String == "user")
        #expect(message?["content"] as? String == prompt)
    }

    @Test func encodesAllowWithTheOriginalInput() {
        let o = object(StreamProtocol.allow(requestId: "r1", inputJSON: ##"{"limit":100,"attended_only":true}"##))
        let response = o?["response"] as? [String: Any]
        let body = response?["response"] as? [String: Any]
        #expect(o?["type"] as? String == "control_response")
        #expect(response?["subtype"] as? String == "success")
        #expect(response?["request_id"] as? String == "r1")
        #expect(body?["behavior"] as? String == "allow")
        let input = body?["updatedInput"] as? [String: Any]
        #expect(input?["limit"] as? Int == 100)
        #expect(input?["attended_only"] as? Bool == true)
    }

    @Test func encodesDenyAndUnsupported() {
        let deny = object(StreamProtocol.deny(requestId: "r2", message: "nope"))
        let denyBody = (deny?["response"] as? [String: Any])?["response"] as? [String: Any]
        #expect(denyBody?["behavior"] as? String == "deny")
        #expect(denyBody?["message"] as? String == "nope")
        let unsupported = object(StreamProtocol.unsupported(requestId: "r5"))
        let r = unsupported?["response"] as? [String: Any]
        #expect(r?["subtype"] as? String == "error")
        #expect(r?["request_id"] as? String == "r5")
    }
}
