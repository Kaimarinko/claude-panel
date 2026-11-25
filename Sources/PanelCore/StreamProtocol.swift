import Foundation

/// One line of the command-line Claude's stream-json output, reduced to what the panel uses.
public enum StreamEvent: Equatable, Sendable {
    /// `tools` is empty when the init message has no `tools` array of strings.
    case initialized(sessionId: String, permissionMode: String?, tools: [String])
    /// `paths` is nil (the policy refuses the call) when: a file tool (Read/Glob/Grep) carries a key
    /// outside its known set; its required key (`file_path` for Read, `pattern` for Glob/Grep) is
    /// missing or not a string; or an optional path key (`path`) isn't a string.
    case toolRequest(requestId: String, toolName: String, inputJSON: String, paths: [String]?)
    case otherControlRequest(requestId: String)
    case mcpStatus(requestId: String, pending: Int, total: Int)
    case result(text: String, isError: Bool, sessionId: String?, deniedTools: [String])
    /// A model turn. Before a verified init it means the run's safety settings were never confirmed.
    case assistant
    case other
}

/// Reads and writes the stream-json protocol used with
/// `--input-format stream-json --output-format stream-json --permission-prompt-tool stdio`.
public enum StreamProtocol {
    public static let pathKeys = ["file_path", "path", "notebook_path"]

    public static func parse(_ line: String) -> StreamEvent {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return unreadable(line) }
        switch type {
        case "system":
            if object["subtype"] as? String == "init", let id = object["session_id"] as? String {
                return .initialized(sessionId: id, permissionMode: object["permissionMode"] as? String,
                                    tools: object["tools"] as? [String] ?? [])
            }
            return .other
        case "control_request":
            guard let id = object["request_id"] as? String, let request = object["request"] as? [String: Any] else {
                return unreadable(line)
            }
            guard request["subtype"] as? String == "can_use_tool", let name = request["tool_name"] as? String else {
                return .otherControlRequest(requestId: id)
            }
            let input = request["input"] as? [String: Any] ?? [:]
            guard let inputJSON = encode(input) else { return .otherControlRequest(requestId: id) }
            return .toolRequest(requestId: id, toolName: name, inputJSON: inputJSON,
                                paths: pathInputs(toolName: name, input: input))
        case "control_response":
            guard let response = object["response"] as? [String: Any],
                  let id = response["request_id"] as? String,
                  let body = response["response"] as? [String: Any],
                  let servers = body["mcpServers"] as? [[String: Any]] else { return .other }
            let pending = servers.filter { $0["status"] as? String == "pending" }.count
            return .mcpStatus(requestId: id, pending: pending, total: servers.count)
        case "result":
            let denied = (object["permission_denials"] as? [[String: Any]] ?? []).compactMap { $0["tool_name"] as? String }
            return .result(text: object["result"] as? String ?? "", isError: object["is_error"] as? Bool ?? false,
                           sessionId: object["session_id"] as? String, deniedTools: denied)
        case "assistant":
            return .assistant
        default:
            return .other
        }
    }

    /// A line the parser can't use. If it is a control request with a findable string request_id, flag it so
    /// the runner answers `unsupported` (the CLI treats that as a deny) instead of waiting for a reply.
    static func unreadable(_ line: String) -> StreamEvent {
        guard line.contains("control_request"),
              let regex = try? NSRegularExpression(pattern: ##""request_id"\s*:\s*"([^"\\]+)""##),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return .other }
        return .otherControlRequest(requestId: String(line[range]))
    }

    /// Input keys the file-reading tools may carry. Any other key on Read/Glob/Grep makes
    /// pathInputs return nil (refused), so a future schema change fails closed.
    static let knownFileToolKeys: [String: Set<String>] = [
        "Read": ["file_path", "offset", "limit", "pages"],
        "Glob": ["pattern", "path"],
        "Grep": ["pattern", "path", "glob", "type", "output_mode", "-A", "-B", "-C", "-n", "-i",
                 "context", "multiline", "head_limit", "offset"],
    ]

    /// String values of the path-like inputs. Glob's pattern can point anywhere, so it is included,
    /// joined onto Glob's `path` when relative (Claude Code resolves it against `path`, not the cwd).
    /// nil when a path key holds a non-string, or a file tool carries an unknown key, so the policy refuses it.
    static func pathInputs(toolName: String, input: [String: Any]) -> [String]? {
        guard let known = knownFileToolKeys[toolName] else { return [] }
        guard Set(input.keys).isSubset(of: known) else { return nil }
        var paths: [String] = []
        // Required key: Read needs file_path, Glob and Grep need pattern.
        let required = toolName == "Read" ? "file_path" : "pattern"
        guard input[required] is String else { return nil }
        for key in pathKeys {
            guard let value = input[key] else { continue }
            guard let string = value as? String else { return nil }
            paths.append(string)
        }
        if toolName == "Glob", let pattern = input["pattern"] as? String {
            if let base = input["path"] as? String, !pattern.hasPrefix("/"), !pattern.hasPrefix("~") {
                paths.append(base + "/" + pattern)
            } else {
                paths.append(pattern)
            }
        }
        return paths
    }

    public static func statusRequest(id: String) -> String {
        line(["type": "control_request", "request_id": id, "request": ["subtype": "mcp_status"]])
    }

    public static func userMessage(_ prompt: String) -> String {
        line(["type": "user", "message": ["role": "user", "content": prompt]])
    }

    public static func allow(requestId: String, inputJSON: String) -> String {
        guard let input = (try? JSONSerialization.jsonObject(with: Data(inputJSON.utf8))) as? [String: Any] else {
            return deny(requestId: requestId, message: "Claude Panel couldn't read this tool's input")
        }
        return line(["type": "control_response",
                     "response": ["subtype": "success", "request_id": requestId,
                                  "response": ["behavior": "allow", "updatedInput": input]]])
    }

    public static func deny(requestId: String, message: String) -> String {
        line(["type": "control_response",
              "response": ["subtype": "success", "request_id": requestId,
                           "response": ["behavior": "deny", "message": message]]])
    }

    /// Answer for control requests the panel doesn't handle, so the CLI isn't left waiting.
    public static func unsupported(requestId: String) -> String {
        line(["type": "control_response",
              "response": ["subtype": "error", "request_id": requestId, "error": "Not supported by Claude Panel"]])
    }

    static func line(_ object: [String: Any]) -> String {
        guard let encoded = encode(object) else {
            assertionFailure("StreamProtocol: unencodable message")
            return "{}\n"
        }
        return encoded + "\n"
    }

    static func encode(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
