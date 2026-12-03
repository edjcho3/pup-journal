import Foundation
import Observation

/// One counted repetition of a command.
struct LoggedRep: Identifiable, Equatable {
    let id = UUID()
    let commandName: String
    let secondsIntoSession: TimeInterval
    let markedAutomatically: Bool
    /// The heard command this rep answered, if it was being waited for, and how long after
    /// the command it came: the dog's response time.
    var answered: (attemptID: UUID, responseTime: TimeInterval)? = nil

    static func == (lhs: LoggedRep, rhs: LoggedRep) -> Bool { lhs.id == rhs.id }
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
    /// Matches the saved CommandAttempt, so the rep that answers it can mark it done.
    let attemptID = UUID()
    let commandName: String
    let heardAt: Date
    /// The position the camera checks for this command (sitting for Sit), if any.
    let expectedPosture: DogPosture?
    /// What the camera saw when the command was heard (nil when it couldn't tell).
    let postureWhenHeard: DogPosture?
    /// True until the camera has seen the dog hold another position for `secondsToHold`.
    /// Needed when the dog was already in the expected position when the command was said, or
    /// the camera couldn't tell (phone tilted, dog out of view): otherwise panning away and
    /// back counted a position the dog never left (Edward's bug clip, 2026-12-03).
    var mustSeeAnotherPositionFirst: Bool
    /// When the camera started seeing the dog in another position, while that still holds.
    var otherPositionSeenSince: Date? = nil
    /// When the camera started seeing the dog in the expected position, if it still does.
    /// The rep counts only after the position has held for `secondsToHold`.
    var postureSeenSince: Date? = nil

    init(commandName: String, heardAt: Date, expectedPosture: DogPosture?, postureWhenHeard: DogPosture?) {
        self.commandName = commandName
        self.heardAt = heardAt
        self.expectedPosture = expectedPosture
        self.postureWhenHeard = postureWhenHeard
        mustSeeAnotherPositionFirst =
            expectedPosture != nil && (postureWhenHeard == nil || postureWhenHeard == expectedPosture)
    }

    /// The dog was seen in the position when the command was said, and hasn't left it since:
    /// the banner says so, since that doesn't count as doing the command.
    var dogWasAlreadyInPosition: Bool {
        mustSeeAnotherPositionFirst && postureWhenHeard != nil && postureWhenHeard == expectedPosture
    }
}

/// Times a training session, counts reps per command, and tracks the command the trainer
/// just said.
@Observable
final class TrainingSessionModel {
    /// How long the dog has to do a command after it is said.
    static let secondsToWait: TimeInterval = 10
    /// How long the camera must see the dog in the position before it counts a rep, so a
    /// flicker while the dog moves is not counted (seen in IMG_2003 at 0:24.5). Half a second
    /// since 2026-12-02: replaying Edward's clips, it counted 9 real reps where a full second
    /// counted 5, each half a second sooner, with no extra wrong ones.
    static let secondsToHold: TimeInterval = 0.5
    /// A + tap this soon after the camera counted the same command is the same rep, not a new one.
    static let secondsTapMeansSameRep: TimeInterval = 5

    private(set) var reps: [LoggedRep] = []
    private(set) var isRunning = false
    private(set) var awaited: AwaitedCommand?
    /// The last rep the camera counted by itself, to tell a following + tap it is the same rep.
    private var lastAutomaticRep: (commandName: String, at: Date)?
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
    /// replaces the old one. `expectedPosture` is what the camera checks for this command,
    /// and `currentPosture` what the camera sees right now.
    /// Returns the command now awaited, to save as an attempt.
    @discardableResult
    func heard(_ commandName: String, expectedPosture: DogPosture? = nil, currentPosture: DogPosture? = nil)
        -> AwaitedCommand
    {
        start()
        let command = AwaitedCommand(
            commandName: commandName, heardAt: now(), expectedPosture: expectedPosture,
            postureWhenHeard: currentPosture)
        awaited = command
        return command
    }

    /// Tells the session the camera now sees the dog in `posture` (nil when it can't tell).
    /// If the dog must first be seen in another position, that position counts once it has
    /// held for `secondsToHold`, checked when it ends (the dog can't get into the expected
    /// position without leaving it). A shorter misread, such as while the phone pans, doesn't.
    /// After that, seeing the expected position starts the hold timer; losing it stops it.
    func dogPostureChanged(to posture: DogPosture?) {
        guard let current = awaited, let expected = current.expectedPosture else { return }
        if current.mustSeeAnotherPositionFirst {
            if let since = current.otherPositionSeenSince, now().timeIntervalSince(since) >= Self.secondsToHold {
                awaited?.mustSeeAnotherPositionFirst = false
            }
            awaited?.otherPositionSeenSince = posture != nil && posture != expected ? now() : nil
        }
        guard awaited?.mustSeeAnotherPositionFirst == false else { return }
        if posture == expected {
            if awaited?.postureSeenSince == nil { awaited?.postureSeenSince = now() }
        } else {
            awaited?.postureSeenSince = nil
        }
    }

    /// Counts the awaited command by itself once the camera has seen the dog in the position
    /// for a full `secondsToHold`. Returns the rep, or nil if nothing was counted. Call this
    /// about `secondsToHold` after the position was first seen.
    @discardableResult
    func countIfHeld(currentPosture: DogPosture?) -> LoggedRep? {
        guard let current = awaited, !current.mustSeeAnotherPositionFirst, let expected = current.expectedPosture,
            currentPosture == expected, let since = current.postureSeenSince,
            now().timeIntervalSince(since) >= Self.secondsToHold
        else { return nil }
        let rep = markRep(for: current.commandName, automatically: true)
        lastAutomaticRep = (current.commandName, now())
        return rep
    }

    /// Counts a rep from a + tap, unless the camera just counted that same command, in which
    /// case the tap is the same rep and nothing is added. Returns nil when ignored.
    @discardableResult
    func markRepFromTap(for commandName: String) -> LoggedRep? {
        if let last = lastAutomaticRep, last.commandName == commandName,
            now().timeIntervalSince(last.at) < Self.secondsTapMeansSameRep
        {
            return nil
        }
        return markRep(for: commandName)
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
        var rep = LoggedRep(commandName: commandName, secondsIntoSession: elapsed, markedAutomatically: automatically)
        if let awaited, awaited.commandName == commandName {
            rep.answered = (awaited.attemptID, now().timeIntervalSince(awaited.heardAt))
            self.awaited = nil
        }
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
