import Foundation
import Observation

/// One counted repetition of a command.
struct LoggedRep: Identifiable, Equatable {
    let id = UUID()
    let commandName: String
    let secondsIntoSession: TimeInterval
    let markedAutomatically: Bool
}

/// What the end-of-session screen shows.
struct SessionSummary: Identifiable, Equatable {
    let id = UUID()
    let duration: TimeInterval
    let totalReps: Int
    /// Reps per command, in the order the commands were first practiced.
    let repsByCommand: [(name: String, count: Int)]

    static func == (lhs: SessionSummary, rhs: SessionSummary) -> Bool { lhs.id == rhs.id }
}

/// Times a training session and counts reps per command.
@Observable
final class TrainingSessionModel {
    private(set) var reps: [LoggedRep] = []
    private(set) var isRunning = false
    private var timeBeforeLastStart: TimeInterval = 0
    private var lastStart: Date?
    private let now: () -> Date

    /// `now` can be replaced in tests to control time.
    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Time trained so far, not counting paused time.
    var elapsed: TimeInterval {
        timeBeforeLastStart + (lastStart.map { now().timeIntervalSince($0) } ?? 0)
    }

    func start() {
        guard !isRunning else { return }
        lastStart = now()
        isRunning = true
    }

    func pause() {
        guard isRunning else { return }
        timeBeforeLastStart = elapsed
        lastStart = nil
        isRunning = false
    }

    /// Counts a rep. The timer starts with the first rep, as in the prototype.
    func markRep(for commandName: String, automatically: Bool = false) {
        start()
        reps.append(LoggedRep(commandName: commandName, secondsIntoSession: elapsed, markedAutomatically: automatically))
    }

    /// Takes back the last rep, for a mistaken tap.
    func undoLastRep() {
        _ = reps.popLast()
    }

    func count(for commandName: String) -> Int {
        reps.count { $0.commandName == commandName }
    }

    func summary() -> SessionSummary {
        var order: [String] = []
        for rep in reps where !order.contains(rep.commandName) { order.append(rep.commandName) }
        return SessionSummary(
            duration: elapsed, totalReps: reps.count,
            repsByCommand: order.map { ($0, count(for: $0)) })
    }

    /// Formats seconds as minutes and seconds, such as "02:07".
    static func clockText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
