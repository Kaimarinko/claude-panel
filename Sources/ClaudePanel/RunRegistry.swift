import AppKit
import PanelCore

/// Background-run state for every button: one run per button, any number of buttons at once.
@MainActor
final class RunRegistry: ObservableObject {
    struct Status: Equatable {
        var running = false
        /// Shown in red under the button for 3 seconds after a failed run.
        var failure: String?
        var lastSessionId: String?
        /// A finished run whose result hasn't been opened yet.
        var unread = false
    }

    @Published private(set) var statuses: [UUID: Status] = [:]
    private var runners: [UUID: BackgroundRunner] = [:]
    private var failureGeneration: [UUID: Int] = [:]
    let notifier: Notifier

    init(notifier: Notifier) {
        self.notifier = notifier
        notifier.onOpen = { [weak self] sessionId in self?.markOpened(sessionId: sessionId) }
    }

    func status(for id: UUID) -> Status { statuses[id] ?? Status() }

    /// Starts a run unless this button already has one; returns false if it was already running.
    /// Every press re-reads the settings, skill and command files, so a rule added since the last run is caught.
    @discardableResult
    func start(_ button: PanelButton) -> Bool {
        guard runners[button.id] == nil else { return false }
        notifier.requestPermissionIfNeeded()
        update(button.id) { $0.running = true; $0.failure = nil }
        guard let executable = CLIPaths.claudeExecutable() else {
            failBeforeLaunch(button, reason: BackgroundRunner.notFoundReason)
            return true
        }
        // Skill and command files too: their allowed-tools can approve connector tools.
        let skillFiles = SkillFiles.read(SkillFiles.paths(home: NSHomeDirectory())) { path in
            RunLog.append("\(ISO8601DateFormatter().string(from: Date()))\tskill check skipped an unreadable file: \(path)")
        }
        let disallowed: [String]
        switch BackgroundRunner.prepare(settingsPath: NSHomeDirectory() + "/.claude/settings.json", skillFiles: skillFiles) {
        case .failure(let refusal):
            failBeforeLaunch(button, reason: refusal.reason)
            return true
        case .success(let list):
            disallowed = list
        }
        let runner = BackgroundRunner(button: button, disallowed: disallowed, executable: executable,
                                      environment: CLIPaths.environment(), log: RunLog.append) { [weak self] outcome in
            self?.finished(button, outcome)
        }
        // register before start(): a launch failure calls finished() synchronously, which clears it
        runners[button.id] = runner
        runner.start()
        return true
    }

    /// A failure before any runner exists: logged here, since only a runner logs its own end.
    private func failBeforeLaunch(_ button: PanelButton, reason: String) {
        RunLog.append(RunSummary.logLine(timestamp: ISO8601DateFormatter().string(from: Date()), buttonName: button.name,
                                         sessionId: nil, outcome: "failed: " + reason, seconds: 0, deniedTools: []))
        finished(button, .failed(reason: reason, sessionId: nil))
    }

    func stop(_ id: UUID) {
        runners[id]?.stop()
    }

    /// Quit path: synchronous, so no `claude` process (or its connector children) outlives the panel.
    /// Each run reports .stopped, which posts no notification.
    func stopAll() {
        BackgroundRunner.terminateAllForQuit(Array(runners.values))
    }

    func openLastResult(_ id: UUID) {
        guard let sessionId = status(for: id).lastSessionId else { return }
        notifier.open(sessionId: sessionId)
    }

    private func markOpened(sessionId: String) {
        for (id, status) in statuses where status.lastSessionId == sessionId {
            update(id) { $0.unread = false }
        }
    }

    private func finished(_ button: PanelButton, _ outcome: BackgroundRunner.Outcome) {
        // Runs can't be (re)started while one is registered, so clearing by id is safe.
        runners[button.id] = nil
        switch outcome {
        case .finished(let sessionId, let text, let denied, let notReady):
            update(button.id) {
                $0.running = false
                if let sessionId { $0.lastSessionId = sessionId; $0.unread = true }
            }
            notifier.post(title: button.name,
                          body: RunSummary.body(resultText: text, blockedCount: denied.count, connectorsNotReady: notReady),
                          sessionId: sessionId)
        case .failed(let reason, let sessionId):
            update(button.id) {
                $0.running = false
                $0.failure = reason
                if let sessionId { $0.lastSessionId = sessionId }
            }
            notifier.post(title: "\(button.name): run failed", body: reason, sessionId: sessionId)
            clearFailure(button.id)
        case .stopped:
            update(button.id) { $0.running = false }
        }
    }

    private func clearFailure(_ id: UUID) {
        let generation = (failureGeneration[id] ?? 0) + 1
        failureGeneration[id] = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.failureGeneration[id] == generation else { return }
                self.update(id) { $0.failure = nil }
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout Status) -> Void) {
        var status = statuses[id] ?? Status()
        change(&status)
        statuses[id] = status
    }
}
