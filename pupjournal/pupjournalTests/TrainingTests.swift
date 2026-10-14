import Foundation
import SwiftData
import Testing

@testable import pupjournal

/// A clock the tests move forward by hand.
final class TestClock {
    var now = Date(timeIntervalSince1970: 0)
    func advance(_ seconds: TimeInterval) { now += seconds }
}

struct TrainingSessionTests {
    let clock = TestClock()

    private func makeSession() -> TrainingSessionModel {
        TrainingSessionModel(now: { [clock] in clock.now })
    }

    @Test func firstRepStartsTheTimer() {
        let session = makeSession()
        #expect(!session.isRunning)
        session.markRep(for: "Sit")
        clock.advance(30)
        #expect(session.isRunning)
        #expect(session.elapsed == 30)
    }

    @Test func pausedTimeIsNotCounted() {
        let session = makeSession()
        session.start()
        clock.advance(10)
        session.pause()
        clock.advance(60)
        session.start()
        clock.advance(5)
        #expect(session.elapsed == 15)
    }

    @Test func countsRepsPerCommandAndUndoRemovesTheLastOne() {
        let session = makeSession()
        session.markRep(for: "Sit")
        session.markRep(for: "Sit")
        session.markRep(for: "Down")
        session.undoLastRep()
        #expect(session.count(for: "Sit") == 2)
        #expect(session.count(for: "Down") == 0)
    }

    @Test func summaryListsCommandsInTheOrderPracticed() {
        let session = makeSession()
        session.markRep(for: "Down")
        clock.advance(20)
        session.markRep(for: "Sit")
        session.markRep(for: "Down")
        let summary = session.summary()
        #expect(summary.totalReps == 3)
        #expect(summary.duration == 20)
        #expect(summary.repsByCommand.map(\.name) == ["Down", "Sit"])
        #expect(summary.repsByCommand.map(\.count) == [2, 1])
    }

    @Test func clockTextShowsMinutesAndSeconds() {
        #expect(TrainingSessionModel.clockText(127) == "02:07")
        #expect(TrainingSessionModel.clockText(0) == "00:00")
    }
}

@MainActor
struct TrainingCommandTests {
    @Test func spokenWordsAreTrimmedLowercasedAndDeduplicated() {
        #expect(TrainingCommand.spokenWords(from: " Sit, sitz ,, SIT ") == ["sit", "sitz"])
        #expect(TrainingCommand.spokenWords(from: "   ").isEmpty)
    }

    @Test func starterCommandsAreAddedOnlyOnce() throws {
        let container = try ModelContainer(
            for: TrainingCommand.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        try TrainingCommand.insertStarterCommandsIfEmpty(in: context)
        try TrainingCommand.insertStarterCommandsIfEmpty(in: context)
        let commands = try context.fetch(FetchDescriptor<TrainingCommand>(sortBy: [SortDescriptor(\.sortOrder)]))
        #expect(commands.count == TrainingCommand.starterCommands.count)
        #expect(commands.first?.name == "Sit")
        #expect(commands.first?.detectableAction == .sit)
    }
}

struct CommandMatcherTests {
    let commands = [
        SpokenCommand(name: "Sit", words: ["sit"]),
        SpokenCommand(name: "Down", words: ["down", "lay", "lie down"]),
    ]

    @Test func hearsACommandInsideASentence() {
        var matcher = CommandMatcher(commands: commands)
        #expect(matcher.newCommand(in: "Okay no Cosmo") == nil)
        #expect(matcher.newCommand(in: "Okay no Cosmo, lay!") == "Down")
    }

    @Test func doesNotRepeatACommandAsTheTranscriptGrows() {
        var matcher = CommandMatcher(commands: commands)
        #expect(matcher.newCommand(in: "sit") == "Sit")
        #expect(matcher.newCommand(in: "sit good boy") == nil)
        #expect(matcher.newCommand(in: "sit good boy sit") == "Sit")
    }

    @Test func matchesWholeWordsOnly() {
        var matcher = CommandMatcher(commands: commands)
        // "play" contains "lay" but is a different word.
        #expect(matcher.newCommand(in: "go play") == nil)
    }

    @Test func checksAlternativeGuessesForAMisheardCommand() {
        // From IMG_1813: the top guess heard "play", a lower guess heard "lay".
        var matcher = CommandMatcher(commands: commands)
        #expect(matcher.newCommand(inAnyOf: ["No play", "Now play", "No lay"]) == "Down")
    }

    @Test func theLastCommandSaidWins() {
        var matcher = CommandMatcher(commands: commands)
        #expect(matcher.newCommand(in: "sit no lie down") == "Down")
    }
}

struct AwaitedCommandTests {
    let clock = TestClock()

    private func makeSession() -> TrainingSessionModel {
        TrainingSessionModel(now: { [clock] in clock.now })
    }

    @Test func waitsTenSecondsAfterACommandIsHeard() {
        let session = makeSession()
        session.heard("Sit")
        clock.advance(4)
        #expect(session.secondsLeftForAwaited == 6)
        clock.advance(6)
        session.expireAwaitedIfTimeIsUp()
        #expect(session.awaited == nil)
    }

    @Test func aRepOfTheAwaitedCommandEndsTheWait() {
        let session = makeSession()
        session.heard("Sit")
        session.markRep(for: "Down")
        #expect(session.awaited?.commandName == "Sit")
        session.markRep(for: "Sit")
        #expect(session.awaited == nil)
    }

    @Test func cancelStopsWaiting() {
        let session = makeSession()
        session.heard("Down")
        session.cancelAwaited()
        #expect(session.awaited == nil)
    }
}

struct RemoveRepTests {
    @Test func minusRemovesOnlyThatCommandsLatestRep() {
        let session = TrainingSessionModel()
        session.markRep(for: "Sit")
        session.markRep(for: "Down")
        session.markRep(for: "Sit")
        session.removeLastRep(for: "Sit")
        #expect(session.count(for: "Sit") == 1)
        #expect(session.count(for: "Down") == 1)
        #expect(session.reps.map(\.commandName) == ["Sit", "Down"])
    }

    @Test func minusDoesNothingWhenThereAreNoReps() {
        let session = TrainingSessionModel()
        session.removeLastRep(for: "Sit")
        #expect(session.reps.isEmpty)
    }
}
