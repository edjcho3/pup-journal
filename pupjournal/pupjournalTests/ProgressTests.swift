import Foundation
import SwiftData
import Testing

@testable import pupjournal

/// The rep that answers a heard command carries the dog's response time.
struct ResponseTimeTests {
    let clock = TestClock()

    private func makeSession() -> TrainingSessionModel {
        TrainingSessionModel(now: { [clock] in clock.now })
    }

    @Test func aTapAfterTheCommandRecordsHowLongTheDogTook() {
        let session = makeSession()
        let command = session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        clock.advance(2.5)
        let rep = session.markRepFromTap(for: "Sit")
        #expect(rep?.answered?.attemptID == command.attemptID)
        #expect(rep?.answered?.responseTime == 2.5)
    }

    @Test func theCameraCountRecordsTheResponseTimeToo() {
        let session = makeSession()
        let command = session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        clock.advance(1)
        session.dogPostureChanged(to: .sitting)
        clock.advance(0.6)
        let rep = session.countIfHeld(currentPosture: .sitting)
        #expect(rep?.answered?.attemptID == command.attemptID)
        // 1 s + 0.6 s isn't exactly 1.6 in binary, so allow a rounding difference.
        #expect(abs((rep?.answered?.responseTime ?? 0) - 1.6) < 0.001)
    }

    @Test func aRepOfAnotherCommandOrAfterTheWaitAnswersNothing() {
        let session = makeSession()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        #expect(session.markRepFromTap(for: "Shake")?.answered == nil)
        clock.advance(TrainingSessionModel.secondsToWait + 1)
        session.expireAwaitedIfTimeIsUp()
        #expect(session.markRepFromTap(for: "Sit")?.answered == nil)
    }
}

/// Day and month summaries from saved reps and heard commands.
@MainActor
struct ProgressSummaryTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func attempt(_ name: String, at date: Date, response: Double?) -> CommandAttempt {
        let attempt = CommandAttempt(id: UUID(), commandName: name, heardAt: date)
        attempt.responseSeconds = response
        return attempt
    }

    private func rep(_ name: String, at date: Date, _ source: RepSource = .tapped) -> RepRecord {
        RepRecord(date: date, commandName: name, source: source)
    }

    @Test func aDayCountsAskedDoneAndAverageResponseForEachCommand() throws {
        let attempts = [
            attempt("Sit", at: date(12, 2, 9), response: 2),
            attempt("Sit", at: date(12, 2, 9, 1), response: 4),
            attempt("Sit", at: date(12, 2, 9, 2), response: nil),  // he didn't sit
            attempt("Sit", at: date(12, 3, 9), response: 1),  // the next day
        ]
        let reps = [
            rep("Sit", at: date(12, 2, 9)), rep("Sit", at: date(12, 2, 9, 1), .camera),
            rep("Shake", at: date(12, 2, 10), .manual),  // logged by hand, never heard
        ]
        let day = try #require(TrainingHistory.interval(ofDay: DateComponents(year: 2026, month: 12, day: 2), calendar: calendar))
        let progress = TrainingHistory.progress(in: day, records: reps, attempts: attempts)
        #expect(progress.map(\.commandName) == ["Sit", "Shake"])
        #expect(progress[0] == CommandProgress(commandName: "Sit", reps: 2, asked: 3, done: 2, averageResponse: 3))
        #expect(progress[0].successText == "Asked 3 · did 2 (67%) · 3.0 s on average")
        #expect(progress[1].successRate == nil)
        #expect(progress[1].successText == nil)
    }

    @Test func aMonthIncludesItsFirstAndLastDayButNotTheNextMonth() throws {
        let attempts = [
            attempt("Sit", at: date(12, 1, 0), response: 1),
            attempt("Sit", at: date(12, 31, 23, 59), response: 3),
            attempt("Sit", at: calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!, response: 9),
        ]
        let month = try #require(
            TrainingHistory.interval(ofMonthContaining: DateComponents(year: 2026, month: 12, day: 15), calendar: calendar))
        let progress = TrainingHistory.progress(in: month, records: [], attempts: attempts)
        #expect(progress.first?.asked == 2)
        #expect(progress.first?.averageResponse == 2)
    }

    @Test func theMonthBeforeJanuaryIsLastYearsDecember() throws {
        let before = try #require(
            TrainingHistory.interval(ofMonthBefore: DateComponents(year: 2027, month: 1, day: 10), calendar: calendar))
        #expect(calendar.dateComponents([.year, .month, .day], from: before.start) == DateComponents(year: 2026, month: 12, day: 1))
    }

    @Test func theMonthSummarySaysHowEachCommandChanged() {
        let december = CommandProgress(commandName: "Sit", reps: 17, asked: 20, done: 17, averageResponse: 2.1)
        let november = CommandProgress(commandName: "Sit", reps: 6, asked: 10, done: 6, averageResponse: 2.6)
        #expect(december.comparison(to: november, periodName: "November") == "Up from 60% in November · 0.5 s faster")
        #expect(november.comparison(to: december, periodName: "December") == "Down from 85% in December · 0.5 s slower")
        #expect(december.comparison(to: nil, periodName: "November") == nil)
    }

    @Test func aHeardDayGetsACalendarDot() {
        let days = TrainingHistory.askedDays(in: [attempt("Sit", at: date(12, 2, 9), response: nil)], calendar: calendar)
        #expect(days == [DateComponents(year: 2026, month: 12, day: 2)])
    }
}

/// Saving and taking back reps keeps the heard command's result in the journal right.
@MainActor
struct CommandAttemptStorageTests {
    @Test func savingTheAnsweringRepMarksTheCommandDoneAndTakingItBackUndoesIt() throws {
        let container = try ModelContainer(
            for: RepRecord.self, CommandAttempt.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let clock = TestClock()
        let session = TrainingSessionModel(now: { clock.now })

        let command = session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        CommandAttempt.save(command, in: context)
        clock.advance(3)
        let rep = try #require(session.markRepFromTap(for: "Sit"))
        RepRecord.save(rep, on: clock.now, source: .tapped, in: context)

        let saved = try #require(try context.fetch(FetchDescriptor<CommandAttempt>()).first)
        #expect(saved.wasDone)
        #expect(saved.responseSeconds == 3)

        RepRecord.delete(repID: rep.id, in: context)
        #expect(!saved.wasDone)
        #expect(try context.fetch(FetchDescriptor<RepRecord>()).isEmpty)
    }
}
