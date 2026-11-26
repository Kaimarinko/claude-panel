import Foundation
import Testing
@testable import PanelCore

/// Drives BackgroundRunner against a fake command-line Claude: a /bin/sh script that reads the
/// runner's stdin lines and prints stream-json lines. FAKE_MODE picks what happens after the prompt.
@MainActor
@Suite(.serialized)
struct BackgroundRunnerTests {
    static let fakeCLI = #"""
    #!/bin/sh
    [ -n "$FAKE_ARGS" ] && { pwd -P; for a in "$@"; do printf '%s\n' "$a"; done; } > "$FAKE_ARGS"
    if [ "$FAKE_MODE" = closedin ]; then exec 0<&-; sleep 3; exit 0; fi
    result='{"type":"result","subtype":"success","is_error":false,"result":"All good","session_id":"sess-1","permission_denials":[]}'
    while IFS= read -r line; do
      case "$line" in
        *'"mcp_status"'*)
          printf '%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"s","response":{"mcpServers":[{"name":"x","status":"connected"}]}}}' ;;
        *'"type":"user"'*)
          case "$FAKE_MODE" in noinit*) ;; *)
            printf '%s\n' "{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"sess-1\",\"permissionMode\":\"$FAKE_PERMISSION_MODE\",\"tools\":[$FAKE_TOOLS]}" ;;
          esac
          case "$FAKE_MODE" in
            tool|noinit-tool)
              # The runner may group-SIGTERM right after answering (noinit-tool), so hold TERM off
              # until the answer is saved, and save it atomically: the test must never read a
              # half-written file. The fake then exits by itself.
              trap '' TERM
              printf '%s\n' "{\"type\":\"control_request\",\"request_id\":\"req-1\",\"request\":{\"subtype\":\"can_use_tool\",\"tool_name\":\"$FAKE_TOOL\",\"input\":{\"q\":\"a\"}}}"
              IFS= read -r answer
              printf '%s\n' "$answer" > "$FAKE_OUT.tmp" && mv "$FAKE_OUT.tmp" "$FAKE_OUT"
              trap - TERM
              printf '%s\n' "$result" ;;
            exit) exit 0 ;;
            late) ( sleep 0.7; printf '%s\n' "$result" ) & exit 0 ;;
            closeout) exec 1>&-; echo closed > "$FAKE_OUT"; sleep 1; exit 0 ;;
            stop) ( trap '' TERM; exec sleep 30 ) & echo $! > "$FAKE_OUT" ;;
            linger) printf '%s\n' "$result"; sleep 0.3; exit 0 ;;
            drain) ( trap '' TERM; exec sleep 30 ) >/dev/null 2>&1 & echo $! > "$FAKE_OUT"; printf '%s\n' "$result" ;;
            noinit-result) printf '%s\n' "$result" ;;
            noinit-assistant) printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[]},"session_id":"sess-1"}' ;;
            hang) ;;
          esac ;;
      esac
    done
    """#

    static let defaultTools = #""Read","Glob","Grep","ToolSearch","Skill","TodoWrite","mcp__x__get_thing""#

    final class Recorder {
        var outcomes: [BackgroundRunner.Outcome] = []
        var logs: [String] = []
    }

    struct Fake {
        let runner: BackgroundRunner
        let recorder: Recorder
        let dir: URL
        let environment: [String: String]
        var out: URL { dir.appendingPathComponent("out.txt") }
        func outText() -> String? { try? String(contentsOf: out, encoding: .utf8) }
    }

    func makeFake(mode: String, env: [String: String] = [:], executable: String? = nil,
                  arguments: [String] = ["--fake"], runTimeout: TimeInterval = 600) throws -> Fake {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("claude")
        try Self.fakeCLI.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var environment = ["PATH": "/usr/bin:/bin", "FAKE_MODE": mode, "FAKE_OUT": dir.appendingPathComponent("out.txt").path,
                           "FAKE_PERMISSION_MODE": "default", "FAKE_TOOLS": Self.defaultTools]
        environment.merge(env) { _, new in new }
        let recorder = Recorder()
        let button = PanelButton(name: "Test", prompt: "Say hi", folder: dir.path, mode: .background)
        let runner = BackgroundRunner(button: button, executable: executable ?? script.path, rawArguments: arguments,
                                      environment: environment, runTimeout: runTimeout,
                                      log: { recorder.logs.append($0) },
                                      onFinish: { recorder.outcomes.append($0) })
        return Fake(runner: runner, recorder: recorder, dir: dir, environment: environment)
    }

    func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !condition() {
            if ProcessInfo.processInfo.systemUptime > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    nonisolated static func groupGone(_ pid: Int32) -> Bool {
        kill(-pid, 0) != 0 && errno == ESRCH
    }

    nonisolated static func processGone(_ pid: Int32) -> Bool {
        kill(pid, 0) != 0 && errno == ESRCH
    }

    // MARK: - Arguments

    @Test func argumentsLockDownTheRun() {
        let args = BackgroundRunner.arguments(disallowed: [])
        #expect(!args.contains("--disallowedTools"))
        #expect(args.contains("--permission-mode"))
        #expect(args[args.firstIndex(of: "--permission-mode")! + 1] == "default")
        #expect(args[args.firstIndex(of: "--tools")! + 1] == BackgroundPolicy.cliTools.joined(separator: ","))
        #expect(args[args.firstIndex(of: "--permission-prompt-tool")! + 1] == "stdio")
    }

    @Test func argumentsPassDisallowedRulesCommaJoined() {
        let args = BackgroundRunner.arguments(disallowed: ["Bash", "Read(//etc/**)"])
        #expect(Array(args.suffix(2)) == ["--disallowedTools", "Bash,Read(//etc/**)"])
    }

    // MARK: - Runs

    @Test func happyPathFinishesOnceWithInitSessionAndAllowsTheRead() async throws {
        let fake = try makeFake(mode: "tool", env: ["FAKE_TOOL": "mcp__x__get_thing"])
        fake.runner.start()
        #expect(await waitUntil(4) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.finished(sessionId: "sess-1", text: "All good", deniedTools: [],
                                                     connectorsNotReady: false)])
        let answer = try #require(fake.outText())
        let object = try #require(try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
        let response = try #require(object["response"] as? [String: Any])
        #expect(response["request_id"] as? String == "req-1")
        let body = try #require(response["response"] as? [String: Any])
        #expect(body["behavior"] as? String == "allow")
        #expect(body["updatedInput"] as? [String: String] == ["q": "a"])
        #expect(fake.recorder.logs.count == 1)
        #expect(fake.recorder.logs.first?.contains("\tsess-1\tfinished\t") == true)
        // Still exactly once a little later.
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(fake.recorder.outcomes.count == 1)
    }

    @Test func launchesInTheButtonFolderWithTheGivenArguments() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brt-args-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let argsFile = dir.appendingPathComponent("args.txt").path
        let fake = try makeFake(mode: "tool", env: ["FAKE_TOOL": "mcp__x__get_thing", "FAKE_ARGS": argsFile],
                                arguments: ["-p", "--tools", "Read,Glob"])
        fake.runner.start()
        #expect(await waitUntil(4) { !fake.recorder.outcomes.isEmpty })
        let lines = try String(contentsOfFile: argsFile, encoding: .utf8).split(separator: "\n").map(String.init)
        // pwd -P keeps /private; Foundation's resolvingSymlinksInPath would drop it.
        let real = try #require(realpath(fake.dir.path, nil))
        defer { free(real) }
        #expect(lines == [String(cString: real), "-p", "--tools", "Read,Glob"])
    }

    @Test func publicInitializerPassesTheLockedDownArguments() async throws {
        let base = try makeFake(mode: "exit")
        let argsFile = base.dir.appendingPathComponent("args.txt").path
        var environment = base.environment
        environment["FAKE_ARGS"] = argsFile
        var outcomes: [BackgroundRunner.Outcome] = []
        let runner = BackgroundRunner(button: PanelButton(name: "P", prompt: "hi", folder: base.dir.path),
                                      disallowed: ["Bash", "Read(//etc/**)"],
                                      executable: base.dir.appendingPathComponent("claude").path,
                                      environment: environment, onFinish: { outcomes.append($0) })
        runner.start()
        #expect(await waitUntil(4) { !outcomes.isEmpty })
        let lines = try String(contentsOfFile: argsFile, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(Array(lines.dropFirst()) == BackgroundRunner.arguments(disallowed: ["Bash", "Read(//etc/**)"]))
    }

    @Test func deniedToolGetsADenyAnswer() async throws {
        let fake = try makeFake(mode: "tool", env: ["FAKE_TOOL": "mcp__x__send_message"])
        fake.runner.start()
        #expect(await waitUntil(4) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.finished(sessionId: "sess-1", text: "All good",
                                                     deniedTools: ["mcp__x__send_message"], connectorsNotReady: false)])
        let answer = try #require(fake.outText())
        #expect(answer.contains(#""behavior":"deny""#))
        #expect(answer.contains(#""request_id":"req-1""#))
        #expect(answer.contains(BackgroundPolicy.denyMessage))
    }

    @Test func exitWithoutResultFails() async throws {
        let fake = try makeFake(mode: "exit")
        fake.runner.start()
        #expect(await waitUntil(4) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: "Run ended unexpectedly", sessionId: "sess-1")])
    }

    @Test func resultPrintedAfterTheCLIExitsStillCounts() async throws {
        // A grandchild holds stdout open and prints the result 0.7s after the CLI process exits.
        let fake = try makeFake(mode: "late")
        fake.runner.start()
        #expect(await waitUntil(4) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.finished(sessionId: "sess-1", text: "All good", deniedTools: [],
                                                     connectorsNotReady: false)])
    }

    @Test func stdoutClosedEarlyWaitsForTheProcessToExit() async throws {
        let fake = try makeFake(mode: "closeout")
        fake.runner.start()
        #expect(await waitUntil(3) { fake.outText() != nil })
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(fake.recorder.outcomes.isEmpty)
        #expect(await waitUntil(3) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: "Run ended unexpectedly", sessionId: "sess-1")])
    }

    @Test func stopReportsStoppedAndKillsTheProcessGroup() async throws {
        let fake = try makeFake(mode: "stop")
        fake.runner.start()
        let pid = try #require(fake.runner.processIdentifier)
        #expect(getpgid(pid) == pid)
        #expect(await waitUntil(3) { (fake.outText() ?? "").hasSuffix("\n") })
        let grandchild = try #require(Int32(fake.outText()!.trimmingCharacters(in: .whitespacesAndNewlines)))
        fake.runner.stop()
        #expect(fake.recorder.outcomes == [.stopped])
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(!Self.processGone(grandchild), "the grandchild ignores SIGTERM, so only SIGKILL ends it")
        #expect(await waitUntil(4) { Self.groupGone(pid) && Self.processGone(grandchild) })
        fake.runner.stop()
        #expect(fake.recorder.outcomes == [.stopped])
    }

    func startStopModeFake() async throws -> (Fake, pid: Int32, grandchild: Int32) {
        let fake = try makeFake(mode: "stop")
        fake.runner.start()
        let pid = try #require(fake.runner.processIdentifier)
        #expect(await waitUntil(3) { (fake.outText() ?? "").hasSuffix("\n") })
        let grandchild = try #require(Int32(fake.outText()!.trimmingCharacters(in: .whitespacesAndNewlines)))
        return (fake, pid, grandchild)
    }

    @Test func terminateAllForQuitEscalatesToSIGKILLBeforeReturning() async throws {
        let (fake, pid, grandchild) = try await startStopModeFake()
        let started = ProcessInfo.processInfo.systemUptime
        BackgroundRunner.terminateAllForQuit([fake.runner])
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        // The grandchild ignores SIGTERM, so the full wait runs before SIGKILL.
        #expect(elapsed >= 1.4 && elapsed < 2.5)
        #expect(fake.recorder.outcomes == [.stopped])
        #expect(await waitUntil(1) { Self.groupGone(pid) && Self.processGone(grandchild) })
    }

    @Test func terminateAllForQuitWaitsOnceForEveryRunAndReportsOnce() async throws {
        let (a, pidA, childA) = try await startStopModeFake()
        let (b, pidB, childB) = try await startStopModeFake()
        let finished = try makeFake(mode: "tool", env: ["FAKE_TOOL": "mcp__x__get_thing"])
        finished.runner.start()
        #expect(await waitUntil(4) { !finished.recorder.outcomes.isEmpty })
        let started = ProcessInfo.processInfo.systemUptime
        BackgroundRunner.terminateAllForQuit([a.runner, b.runner, finished.runner])
        #expect(ProcessInfo.processInfo.systemUptime - started < 2.5)
        #expect(a.recorder.outcomes == [.stopped])
        #expect(b.recorder.outcomes == [.stopped])
        #expect(finished.recorder.outcomes.count == 1)
        #expect(await waitUntil(1) {
            Self.groupGone(pidA) && Self.groupGone(pidB) && Self.processGone(childA) && Self.processGone(childB)
        })
        BackgroundRunner.terminateAllForQuit([a.runner])
        #expect(a.recorder.outcomes == [.stopped])
    }

    @Test func terminateAllForQuitEndsGroupsStillDrainingAfterTheirRunReported() async throws {
        // drain: a grandchild that ignores SIGTERM outlives the reported run, as a connector server can.
        let fake = try makeFake(mode: "drain")
        var outcomes: [BackgroundRunner.Outcome] = []
        var runner: BackgroundRunner? = BackgroundRunner(
            button: PanelButton(name: "D", prompt: "hi", folder: fake.dir.path),
            executable: fake.dir.appendingPathComponent("claude").path, rawArguments: [],
            environment: fake.environment, onFinish: { outcomes.append($0) })
        weak var released = runner
        runner?.start()
        let pid = try #require(runner?.processIdentifier)
        #expect(await waitUntil(4) { !outcomes.isEmpty })
        let reportedAt = ProcessInfo.processInfo.systemUptime
        guard case .finished = outcomes.first else {
            Issue.record("expected a finished run, got \(outcomes)")
            return
        }
        let grandchild = try #require(Int32((fake.outText() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        runner = nil
        #expect(await waitUntil(2) { released == nil })
        #expect(BackgroundRunner.drainingGroups.contains(pid))
        #expect(!Self.groupGone(pid))
        // The runner's own delayed group-kill fires 5s after the result; quit must not wait for it.
        #expect(ProcessInfo.processInfo.systemUptime - reportedAt < 3)
        BackgroundRunner.terminateAllForQuit([])
        #expect(ProcessInfo.processInfo.systemUptime - reportedAt < 5)
        #expect(await waitUntil(1) { Self.groupGone(pid) && Self.processGone(grandchild) })
        #expect(!BackgroundRunner.drainingGroups.contains(pid))
    }

    @Test func runTimeoutFailsAndEndsTheGroup() async throws {
        let fake = try makeFake(mode: "hang", runTimeout: 1)
        fake.runner.start()
        let pid = try #require(fake.runner.processIdentifier)
        #expect(await waitUntil(3) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: "Timed out", sessionId: "sess-1")])
        #expect(await waitUntil(1.5) { Self.groupGone(pid) })
    }

    @Test(arguments: [
        ("bypassPermissions", defaultTools),
        ("default", defaultTools + #","Bash""#),
        ("default", ""),
    ])
    func tripwireFailsOnUnexpectedModeOrTools(mode: String, tools: String) async throws {
        let fake = try makeFake(mode: "hang", env: ["FAKE_PERMISSION_MODE": mode, "FAKE_TOOLS": tools])
        fake.runner.start()
        let pid = try #require(fake.runner.processIdentifier)
        #expect(await waitUntil(3) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: "Safety check failed: unexpected permission mode or tools",
                                                   sessionId: "sess-1")])
        #expect(await waitUntil(1.5) { Self.groupGone(pid) })
    }

    @Test func toolRequestBeforeInitIsDeniedAndFailsTheRun() async throws {
        let fake = try makeFake(mode: "noinit-tool", env: ["FAKE_TOOL": "mcp__x__get_thing"])
        fake.runner.start()
        let pid = try #require(fake.runner.processIdentifier)
        #expect(await waitUntil(3) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: BackgroundRunner.safetyReason, sessionId: nil)])
        #expect(await waitUntil(2) { fake.outText() != nil })
        let answer = try #require(fake.outText())
        #expect(answer.contains(#""behavior":"deny""#))
        #expect(answer.contains(#""request_id":"req-1""#))
        #expect(await waitUntil(1.5) { Self.groupGone(pid) })
    }

    @Test(arguments: ["noinit-result", "noinit-assistant"])
    func resultOrAssistantBeforeInitFailsTheRun(mode: String) async throws {
        let fake = try makeFake(mode: mode)
        fake.runner.start()
        let pid = try #require(fake.runner.processIdentifier)
        #expect(await waitUntil(3) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: BackgroundRunner.safetyReason, sessionId: nil)])
        #expect(await waitUntil(1.5) { Self.groupGone(pid) })
    }

    nonisolated static func openFDCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
    }

    final class Registry {
        var runners: [Int: BackgroundRunner] = [:]
        var outcomes: [Int: BackgroundRunner.Outcome] = [:]
    }

    @Test func runsReleasedFromOnFinishLeakNoDescriptors() async throws {
        let baseline = Self.openFDCount()
        let registry = Registry()
        weak var lastRunner: BackgroundRunner?
        var heldHandles: [FileHandle] = []
        for i in 0..<5 {
            // linger: the CLI keeps stdout open briefly after the result, so EOF arrives after the release.
            let fake = try makeFake(mode: "linger")
            // Rebuild with an onFinish that releases the runner, as the app's registry will.
            let runner = BackgroundRunner(button: PanelButton(name: "R\(i)", prompt: "hi", folder: fake.dir.path),
                                          executable: fake.dir.appendingPathComponent("claude").path,
                                          rawArguments: [], environment: fake.environment,
                                          onFinish: { outcome in
                                              registry.outcomes[i] = outcome
                                              registry.runners[i] = nil
                                          })
            registry.runners[i] = runner
            // Process keeps the pipe alive after the runner goes; hold the handle to model that.
            heldHandles.append(runner.stdoutReadHandle)
            lastRunner = runner
            runner.start()
        }
        #expect(await waitUntil(4) { registry.outcomes.count == 5 })
        #expect(registry.runners.isEmpty)
        #expect(registry.outcomes.values.allSatisfy {
            if case .finished = $0 { return true } else { return false }
        })
        #expect(await waitUntil(3) { lastRunner == nil })
        // Released runners' read handlers must not keep firing after EOF, even while their handle lives on.
        try await Task.sleep(nanoseconds: 500_000_000)
        let calls = BackgroundRunner.readHandlerCalls.count
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(BackgroundRunner.readHandlerCalls.count - calls == 0)
        heldHandles.removeAll()
        #expect(await waitUntil(3) { Self.openFDCount() <= baseline }, "fds: baseline \(baseline), now \(Self.openFDCount())")
    }

    @Test func writeToAClosedStdinFailsAsLostContact() async throws {
        let fake = try makeFake(mode: "closedin")
        fake.runner.start()
        #expect(await waitUntil(3) { !fake.recorder.outcomes.isEmpty })
        #expect(fake.recorder.outcomes == [.failed(reason: "Lost contact with Claude", sessionId: nil)])
    }

    @Test func launchFailureReportsOnceBeforeStartReturns() throws {
        let fake = try makeFake(mode: "tool", executable: "/nonexistent/claude")
        fake.runner.start()
        #expect(fake.recorder.outcomes.count == 1)
        guard case .failed(let reason, nil) = fake.recorder.outcomes.first else {
            Issue.record("expected a failure, got \(fake.recorder.outcomes)")
            return
        }
        #expect(reason.hasPrefix("Couldn't start Claude"))
        #expect(fake.runner.processIdentifier == nil)
        #expect(fake.runner.readHandlersCleared)
    }
}
