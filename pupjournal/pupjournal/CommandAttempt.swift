import Foundation
import SwiftData

/// One time the app heard the trainer say a command, and whether the dog did it within the
/// wait (counted by the camera or a + tap), for success rates and response times. Saved from
/// 2026-12-02 on; earlier days only have reps.
@Model
final class CommandAttempt {
    /// Matches the AwaitedCommand it was saved from.
    @Attribute(.unique) var id: UUID
    var commandName: String
    var heardAt: Date
    /// Seconds from the command to the rep that answered it, or nil if the dog didn't do it.
    var responseSeconds: Double?
    /// The rep that answered it, so taking that rep back makes it not done again.
    var repID: UUID?

    init(id: UUID, commandName: String, heardAt: Date) {
        self.id = id
        self.commandName = commandName
        self.heardAt = heardAt
    }

    var wasDone: Bool { responseSeconds != nil }

    /// Saves a command the app just heard.
    static func save(_ command: AwaitedCommand, in context: ModelContext) {
        context.insert(CommandAttempt(id: command.attemptID, commandName: command.commandName, heardAt: command.heardAt))
    }

    /// Marks the heard command a rep answered as done, if the rep answered one.
    static func markDone(by rep: LoggedRep, in context: ModelContext) {
        guard let answered = rep.answered else { return }
        let attemptID = answered.attemptID
        for attempt in fetch(#Predicate { $0.id == attemptID }, in: context) {
            attempt.responseSeconds = answered.responseTime
            attempt.repID = rep.id
        }
    }

    /// Makes the command a taken-back rep had answered not done again.
    static func undo(repID: UUID, in context: ModelContext) {
        for attempt in fetch(#Predicate { $0.repID == repID }, in: context) {
            attempt.responseSeconds = nil
            attempt.repID = nil
        }
    }

    private static func fetch(_ predicate: Predicate<CommandAttempt>, in context: ModelContext) -> [CommandAttempt] {
        // If the fetch ever fails, one attempt keeps its old result; the session itself is fine.
        (try? context.fetch(FetchDescriptor(predicate: predicate))) ?? []
    }
}

/// How one command went over a day or a month.
struct CommandProgress: Equatable {
    let commandName: String
    /// Every rep, however it was counted (camera, tap or logged by hand).
    let reps: Int
    /// Times the app heard the command.
    let asked: Int
    /// Of those, how many the dog did within the wait.
    let done: Int
    /// Average seconds from command to rep, over the commands done.
    let averageResponse: TimeInterval?

    /// Share of heard commands the dog did, or nil when none were heard (reps tapped or
    /// logged without saying the command).
    var successRate: Double? { asked > 0 ? Double(done) / Double(asked) : nil }

    /// "Asked 12 · did 9 (75%) · 2.1 s on average", or nil when the command was never heard.
    var successText: String? {
        guard let successRate else { return nil }
        var text = "Asked \(asked) · did \(done) (\(Self.percent(successRate)))"
        if let averageResponse { text += " · " + Self.seconds(averageResponse) + " on average" }
        return text
    }

    /// How this compares with the same command in an earlier period, such as
    /// "Up from 60% in November · 0.5 s faster", or nil when there is nothing to compare.
    func comparison(to earlier: CommandProgress?, periodName: String) -> String? {
        guard let earlier else { return nil }
        var parts: [String] = []
        if let now = successRate, let before = earlier.successRate {
            let change = Int((now * 100).rounded()) - Int((before * 100).rounded())
            parts.append(
                change == 0
                    ? "Same \(Self.percent(before)) as in \(periodName)"
                    : "\(change > 0 ? "Up" : "Down") from \(Self.percent(before)) in \(periodName)")
        }
        if let now = averageResponse, let before = earlier.averageResponse {
            let change = ((before - now) * 10).rounded() / 10  // seconds faster, to a tenth
            if change != 0 {
                parts.append("\(Self.seconds(abs(change))) \(change > 0 ? "faster" : "slower")")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
    private static func seconds(_ value: TimeInterval) -> String { String(format: "%.1f s", value) }
}

extension TrainingHistory {
    /// Every day the app heard at least one command.
    static func askedDays(in attempts: [CommandAttempt], calendar: Calendar = .current) -> Set<DateComponents> {
        Set(attempts.map { dayKey($0.heardAt, calendar: calendar) })
    }

    /// The whole of `day`, midnight to midnight.
    static func interval(ofDay day: DateComponents, calendar: Calendar = .current) -> DateInterval? {
        calendar.date(from: dayKey(day)).flatMap { calendar.dateInterval(of: .day, for: $0) }
    }

    /// The whole month that `day` falls in.
    static func interval(ofMonthContaining day: DateComponents, calendar: Calendar = .current) -> DateInterval? {
        calendar.date(from: dayKey(day)).flatMap { calendar.dateInterval(of: .month, for: $0) }
    }

    /// The month before the one that `day` falls in.
    static func interval(ofMonthBefore day: DateComponents, calendar: Calendar = .current) -> DateInterval? {
        guard let month = interval(ofMonthContaining: day, calendar: calendar),
            let dayBefore = calendar.date(byAdding: .day, value: -1, to: month.start)
        else { return nil }
        return calendar.dateInterval(of: .month, for: dayBefore)
    }

    /// How each command went in `interval`, in the order it was first practiced.
    static func progress(in interval: DateInterval, records: [RepRecord], attempts: [CommandAttempt]) -> [CommandProgress] {
        // DateInterval.contains includes the end, which is the next day's (or month's) first moment.
        func isInside(_ date: Date) -> Bool { date >= interval.start && date < interval.end }
        let reps = records.filter { isInside($0.date) }
        let asked = attempts.filter { isInside($0.heardAt) }
        let firstSeen = (reps.map { ($0.commandName, $0.date) } + asked.map { ($0.commandName, $0.heardAt) })
            .sorted { $0.1 < $1.1 }
        var order: [String] = []
        for (name, _) in firstSeen where !order.contains(name) { order.append(name) }
        return order.map { name in
            let commandAsked = asked.filter { $0.commandName == name }
            let times = commandAsked.compactMap(\.responseSeconds)
            return CommandProgress(
                commandName: name, reps: reps.count { $0.commandName == name }, asked: commandAsked.count,
                done: times.count, averageResponse: times.isEmpty ? nil : times.reduce(0, +) / Double(times.count))
        }
    }
}
