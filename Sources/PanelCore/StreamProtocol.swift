import Foundation

/// One line of the command-line Claude's stream-json output, reduced to what the panel uses.
public enum StreamEvent: Equatable, Sendable {
    case initialized(sessionId: String)
    /// `paths` is nil when a path-like input wasn't a string.
    case toolRequest(requestId: String, toolName: String, inputJSON: String, paths: [String]?)
    case otherControlRequest(requestId: String)
    case mcpStatus(requestId: String, pending: Int, total: Int)
    case result(text: String, isError: Bool, sessionId: String?, deniedTools: [String])
    case other
}

/// Reads and writes the stream-json protocol used with
/// `--input-format stream-json --output-format stream-json --permission-prompt-tool stdio`.
public enum StreamProtocol {
    public static let pathKeys = ["file_path", "path", "notebook_path"]

    public static func parse(_ line: String) -> StreamEvent {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return .other }
        switch type {
        case "system":
            if object["subtype"] as? String == "init", let id = object["session_id"] as? String {
                return .initialized(sessionId: id)
            }
            return .other
        case "control_request":
            guard let id = object["request_id"] as? String, let request = object["request"] as? [String: Any] else { return .other }
            guard request["subtype"] as? String == "can_use_tool", let name = request["tool_name"] as? String else {
                return .otherControlRequest(requestId: id)
            }
            let input = request["input"] as? [String: Any] ?? [:]
            return .toolRequest(requestId: id, toolName: name, inputJSON: encode(input) ?? "{}",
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
        default:
            return .other
        }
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
        if let known = knownFileToolKeys[toolName], !Set(input.keys).isSubset(of: known) { return nil }
        var paths: [String] = []
        for key in pathKeys {
            guard let value = input[key] else { continue }
            guard let string = value as? String else { return nil }
            paths.append(string)
        }
        if toolName == "Glob", let value = input["pattern"] {
            guard let pattern = value as? String else { return nil }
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
        let input = (try? JSONSerialization.jsonObject(with: Data(inputJSON.utf8))) ?? [String: Any]()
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
        (encode(object) ?? "{}") + "\n"
    }

    static func encode(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
