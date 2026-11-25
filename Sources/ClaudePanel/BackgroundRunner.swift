import Foundation
import PanelCore

/// One background run: launches the command-line Claude, waits for connectors, sends the
/// prompt, answers every tool request with BackgroundPolicy, and reports exactly once.
@MainActor
final class BackgroundRunner {
    enum Outcome: Equatable {
        case finished(sessionId: String?, text: String, deniedTools: [String], connectorsNotReady: Bool)
        case failed(reason: String, sessionId: String?)
        case stopped
    }

    static let model = "claude-opus-5-5"
    static let readyTimeout: TimeInterval = 20
    static let runTimeout: TimeInterval = 600
    static let arguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--model", model, "--permission-mode", "default",
        "--permission-prompt-tool", "stdio", "--setting-sources", "user",
        // Only these built-in tools exist in the run. A skill's `allowed-tools` can't grant Bash,
        // Write, Agent etc. behind the panel's back (verified 25/11: without this, a skill ran Bash
        // unprompted). BackgroundPolicy allows Skill only because of this list.
        "--tools", BackgroundPolicy.cliTools.joined(separator: ","),
    ]

    private let button: PanelButton
    private let onFinish: (Outcome) -> Void
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var buffer = LineBuffer()
    private var stderrTail = ""
    private var sessionId: String?
    private var promptSent = false
    private var inputClosed = false
    private var connectorsNotReady = false
    private var statusCounter = 0
    private var statusTimer: Timer?
    private var timeoutWork: DispatchWorkItem?
    private var finished = false
    private var stopRequested = false
    private var deniedSoFar: [String] = []
    private let startedAt = Date()

    init(button: PanelButton, onFinish: @escaping (Outcome) -> Void) {
        self.button = button
        self.onFinish = onFinish
    }

    /// Launches the run. A launch failure is reported through onFinish before this returns.
    func start() {
        guard let exe = CLIPaths.claudeExecutable() else {
            finish(.failed(reason: "Claude command line not found", sessionId: nil))
            return
        }
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = Self.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: button.folder)
        process.environment = CLIPaths.environment()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // Handlers run on a background queue; DispatchQueue.main keeps chunks in order.
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(data) } }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receiveStderr(data) } }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.processEnded() } }
        }
        do {
            try process.run()
        } catch {
            finish(.failed(reason: "Couldn't start Claude: \(error.localizedDescription)", sessionId: nil))
            return
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.timeOut() } }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.runTimeout, execute: work)
    }

    /// Stop run: reports .stopped now, then ends the process.
    func stop() {
        guard !finished else { return }
        stopRequested = true
        finish(.stopped)
        terminateProcess()
    }

    // MARK: - Protocol

    private func pollStatus() {
        guard !promptSent else { statusTimer?.invalidate(); return }
        if Date().timeIntervalSince(startedAt) >= Self.readyTimeout {
            connectorsNotReady = true
            sendPrompt()
            return
        }
        statusCounter += 1
        write(StreamProtocol.statusRequest(id: "panel-status-\(statusCounter)"))
    }

    private func sendPrompt() {
        guard !promptSent else { return }
        promptSent = true
        statusTimer?.invalidate()
        statusTimer = nil
        write(StreamProtocol.userMessage(button.prompt))
    }

    private func receive(_ data: Data) {
        if data.isEmpty {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            if let last = buffer.flush() { handle(last) }
            return
        }
        for line in buffer.append(data) { handle(line) }
    }

    private func receiveStderr(_ data: Data) {
        if data.isEmpty { stderrPipe.fileHandleForReading.readabilityHandler = nil; return }
        stderrTail = String((stderrTail + String(decoding: data, as: UTF8.self)).suffix(300))
    }

    private func handle(_ line: String) {
        switch StreamProtocol.parse(line) {
        case .initialized(let id, _, _):
            sessionId = id
        case .mcpStatus(_, let pending, _):
            if pending == 0 { sendPrompt() }
        case .toolRequest(let id, let name, let inputJSON, let paths):
            switch BackgroundPolicy.decide(toolName: name, paths: paths, folder: button.folder, home: NSHomeDirectory()) {
            case .allow:
                write(StreamProtocol.allow(requestId: id, inputJSON: inputJSON))
            case .deny(let message):
                deniedSoFar.append(name)
                write(StreamProtocol.deny(requestId: id, message: message))
            }
        case .otherControlRequest(let id):
            write(StreamProtocol.unsupported(requestId: id))
        case .result(let text, let isError, let resultSession, let denied):
            if sessionId == nil { sessionId = resultSession }
            if let reason = RunSummary.failureReason(resultText: text, isError: isError) {
                finish(.failed(reason: reason, sessionId: sessionId))
            } else {
                finish(.finished(sessionId: sessionId, text: text, deniedTools: denied.isEmpty ? deniedSoFar : denied,
                                 connectorsNotReady: connectorsNotReady))
            }
            closeInput()
        case .other:
            break
        }
    }

    private func write(_ line: String) {
        guard !inputClosed else { return }
        // SIGPIPE is ignored app-wide, so a closed pipe throws here instead of killing the panel.
        try? stdinPipe.fileHandleForWriting.write(contentsOf: Data(line.utf8))
    }

    /// Closing stdin ends the CLI after its turn; if it lingers, it is terminated after 5s.
    private func closeInput() {
        guard !inputClosed else { return }
        inputClosed = true
        try? stdinPipe.fileHandleForWriting.close()
        let process = self.process
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if process.isRunning { process.terminate() }
        }
    }

    // MARK: - Ending

    private func timeOut() {
        guard !finished else { return }
        finish(.failed(reason: "Timed out", sessionId: sessionId))
        terminateProcess()
    }

    private func terminateProcess() {
        inputClosed = true
        try? stdinPipe.fileHandleForWriting.close()
        let process = self.process
        guard process.isRunning else { return }
        process.terminate()
        // Captured strongly: the runner may be released before this fires.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// The process exited. Output already read may still be queued, so wait briefly before
    /// deciding that no result came.
    private func processEnded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.finished else { return }
                if self.stopRequested {
                    self.finish(.stopped)
                } else {
                    self.finish(.failed(reason: "Run ended unexpectedly", sessionId: self.sessionId))
                }
            }
        }
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        statusTimer?.invalidate()
        statusTimer = nil
        timeoutWork?.cancel()
        let label: String
        var denied = deniedSoFar
        switch outcome {
        case .finished(_, _, let d, _):
            label = "finished"
            denied = d
        case .failed(let reason, _):
            label = "failed: " + reason + (stderrTail.isEmpty ? "" : " | stderr: " + stderrTail.replacingOccurrences(of: "\n", with: " "))
        case .stopped:
            label = "stopped"
        }
        RunLog.append(RunSummary.logLine(timestamp: RunLog.timestamp(), buttonName: button.name, sessionId: sessionId,
                                         outcome: label, seconds: Int(Date().timeIntervalSince(startedAt)), deniedTools: denied))
        onFinish(outcome)
    }
}
