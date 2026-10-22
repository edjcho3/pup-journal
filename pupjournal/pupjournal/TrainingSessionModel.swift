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

/// A command the trainer just said, which the dog now has a short time to do.
struct AwaitedCommand: Equatable {
    let commandName: String
    let heardAt: Date
}

/// Times a training session, counts reps per command, and tracks the command the trainer
/// just said.
@Observable
final class TrainingSessionModel {
    /// How long the dog has to do a command after it is said.
    static let secondsToWait: TimeInterval = 10

    private(set) var reps: [LoggedRep] = []
    private(set) var isRunning = false
    private(set) var awaited: AwaitedCommand?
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

    /// Starts waiting for the dog to do a command the trainer just said. A new command
    /// replaces the old one.
    func heard(_ commandName: String) {
        start()
        awaited = AwaitedCommand(commandName: commandName, heardAt: now())
    }

    func cancelAwaited() {
        awaited = nil
    }

    /// Seconds left to do the awaited command, or nil if nothing is awaited or time is up.
    var secondsLeftForAwaited: TimeInterval? {
        guard let awaited else { return nil }
        let left = Self.secondsToWait - now().timeIntervalSince(awaited.heardAt)
        return left > 0 ? left : nil
    }

    /// Stops waiting once the time is up.
    func expireAwaitedIfTimeIsUp() {
        if awaited != nil && secondsLeftForAwaited == nil { awaited = nil }
    }

    /// Counts a rep. The timer starts with the first rep, as in the prototype. A rep of the
    /// awaited command ends the wait.
    @discardableResult
    func markRep(for commandName: String, automatically: Bool = false) -> LoggedRep {
        start()
        if awaited?.commandName == commandName { awaited = nil }
        let rep = LoggedRep(commandName: commandName, secondsIntoSession: elapsed, markedAutomatically: automatically)
        reps.append(rep)
        return rep
    }

    /// Takes back the last rep, for a mistaken tap.
    @discardableResult
    func undoLastRep() -> LoggedRep? {
        reps.popLast()
    }

    /// Takes back the most recent rep of one command.
    @discardableResult
    func removeLastRep(for commandName: String) -> LoggedRep? {
        guard let index = reps.lastIndex(where: { $0.commandName == commandName }) else { return nil }
        return reps.remove(at: index)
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
