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

struct CommandSpotterTests {
    let commands = [
        SpokenCommand(name: "Sit", words: ["sit"]),
        SpokenCommand(name: "Down", words: ["down", "lay", "lay down"]),
        SpokenCommand(name: "Come", words: ["come here"]),
    ]

    @Test func hearsACommandInsideASentence() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Okay no Cosmo", phraseStart: 1) == [])
        #expect(spotter.newCommands(in: "That's gonna sit.", phraseStart: 22.9) == ["Sit"])
    }

    @Test func aQuickGuessAndItsFinalVersionCountOnce() {
        // From IMG_1988: the quick guess "Cosmo" grows to "Cosmo sit" while it's being said,
        // then the final "Cosmo sit." arrives with a slightly different start time.
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Cosmo", phraseStart: 4.92) == [])
        #expect(spotter.newCommands(in: "Cosmo sit", phraseStart: 4.92) == ["Sit"])
        #expect(spotter.newCommands(in: "Cosmo sit.", phraseStart: 5.01) == [])
        // Said again later, it counts again.
        #expect(spotter.newCommands(in: "Sit", phraseStart: 20) == ["Sit"])
    }

    @Test func matchesWholeWordsOnly() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "go play outside", phraseStart: 0) == [])
    }

    @Test func understandsCommonMishearings() {
        // From IMG_2003: "lay" was written as "layout", and "sit" as "set".
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "How's that layout?", phraseStart: 27) == ["Down"])
        #expect(spotter.newCommands(in: "Okay how's my set?", phraseStart: 83) == ["Sit"])
    }

    @Test func twoCommandsInOnePhraseComeInTheOrderSaid() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Cosmo lay down, come here", phraseStart: 0) == ["Down", "Come"])
    }
}

@MainActor
struct DuplicateWordTests {
    let others = [SpokenCommand(name: "Sit", words: ["sit"]), SpokenCommand(name: "Down", words: ["lay"])]

    @Test func warnsWhenAnotherCommandUsesTheWord() {
        let conflicts = TrainingCommand.conflicts(in: ["paw", "Sit"], with: others)
        #expect(conflicts.map(\.word) == ["Sit"])
        #expect(conflicts.map(\.usedBy) == ["Sit"])
    }

    @Test func warnsAboutAnotherCommandsCommonMishearing() {
        // "layout" is automatically treated as Down's "lay".
        #expect(TrainingCommand.conflicts(in: ["layout"], with: others).map(\.usedBy) == ["Down"])
    }

    @Test func noWarningForNewWords() {
        #expect(TrainingCommand.conflicts(in: ["shake", "paw"], with: others).isEmpty)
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

struct PostureTests {
    // Measurements taken from IMG_2003, where Edward noted when Cosmo sat and lay down.
    @Test func readsSittingFromAHighChestOverTuckedFrontLegs() {
        let sitting = PostureMeasurements(backTilt: 63, rearHeight: 0.21, frontHeight: 1.03, frontReach: -0.04)
        #expect(PostureReader.posture(from: sitting) == .sitting)
    }

    @Test func readsLyingFromALowChest() {
        let lying = PostureMeasurements(backTilt: 9, rearHeight: 0.17, frontHeight: 0.33, frontReach: 0.25)
        #expect(PostureReader.posture(from: lying) == .lyingDown)
    }

    @Test func readsLyingWithTheHeadUpFromFrontLegsStretchedForward() {
        // At 0:50.5 Cosmo lay with his head raised; only the front legs give it away.
        let headUp = PostureMeasurements(backTilt: 33, rearHeight: -0.02, frontHeight: 0.64, frontReach: 0.32)
        #expect(PostureReader.posture(from: headUp) == .lyingDown)
    }

    @Test func readsStandingFromRaisedHips() {
        let standing = PostureMeasurements(backTilt: -8, rearHeight: 0.93, frontHeight: 0.77, frontReach: -0.1)
        #expect(PostureReader.posture(from: standing) == .standing)
    }

    @Test func aPostureMustHoldBeforeItIsReported() {
        var smoother = PostureSmoother(window: 5, needed: 3)
        smoother.add(.standing)
        smoother.add(.standing)
        #expect(smoother.add(.standing) == .standing)
        // One stray reading doesn't change it.
        #expect(smoother.add(.sitting) == .standing)
        smoother.add(.sitting)
        #expect(smoother.add(.sitting) == .sitting)
    }

    @Test func forgetsThePostureWhenTheDogCantBeSeen() {
        var smoother = PostureSmoother(window: 3, needed: 2)
        smoother.add(.sitting)
        smoother.add(.sitting)
        smoother.add(nil)
        smoother.add(nil)
        #expect(smoother.add(nil) == nil)
    }
}

struct AlreadyInPositionTests {
    @Test func aCommandTheDogIsAlreadyDoingIsMarked() {
        // From an early demo: Cosmo was already sitting when "sit" was said.
        let session = TrainingSessionModel()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .sitting)
        #expect(session.awaited?.dogWasAlreadyInPosition == true)
    }

    @Test func standingUpLetsTheCommandBeDoneForReal() {
        let session = TrainingSessionModel()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .sitting)
        session.dogPostureChanged(to: nil)  // a moment the camera can't tell doesn't count
        #expect(session.awaited?.dogWasAlreadyInPosition == true)
        session.dogPostureChanged(to: .standing)
        #expect(session.awaited?.dogWasAlreadyInPosition == false)
        // Sitting again after standing up is the real thing, so it isn't flagged again.
        session.dogPostureChanged(to: .sitting)
        #expect(session.awaited?.dogWasAlreadyInPosition == false)
    }

    @Test func aDogInAnotherPositionIsNotMarked() {
        let session = TrainingSessionModel()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        #expect(session.awaited?.dogWasAlreadyInPosition == false)
    }

    @Test func commandsTheCameraCantCheckAreNeverMarked() {
        let session = TrainingSessionModel()
        session.heard("Shake", expectedPosture: nil, currentPosture: nil)
        #expect(session.awaited?.dogWasAlreadyInPosition == false)
    }
}

struct CameraAngleTests {
    @Test func uprightPhoneLooksLevelAndFlatPhoneLooksStraightDown() {
        #expect(abs(CameraAngle.tiltDownDegrees(gravityZ: 0)) < 0.001)
        #expect(abs(CameraAngle.tiltDownDegrees(gravityZ: -1) - 90) < 0.001)
    }

    @Test func positionsAreReadOnlyNearLevel() {
        // Propped on the floor like IMG_2003: roughly level.
        #expect(CameraAngle.canReadPosture(tiltDown: 10))
        // Held up and looking down at the dog, like the handheld clips.
        #expect(!CameraAngle.canReadPosture(tiltDown: 55))
    }
}
