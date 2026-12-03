import CoreGraphics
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
        SpokenCommand(name: "Shake", words: ["shake", "paw"]),
    ]

    @Test func hearsACommandInsideASentence() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Okay no Cosmo", isFinal: false) == [])
        #expect(spotter.newCommands(in: "Okay no Cosmo, that's gonna sit", isFinal: false) == ["Sit"])
    }

    @Test func aQuickGuessAndItsFinalVersionCountOnce() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Cosmo", isFinal: false) == [])
        #expect(spotter.newCommands(in: "Cosmo sit", isFinal: false) == ["Sit"])
        #expect(spotter.newCommands(in: "Cosmo sit.", isFinal: true) == [])
        // Said again later, it counts again.
        #expect(spotter.newCommands(in: "Sit", isFinal: false) == ["Sit"])
    }

    @Test func everyRepeatOfACommandCounts() {
        // Edward's voice memo: 7 shakes, the first misheard as "Shik" in the quick guess.
        var spotter = CommandSpotter(commands: commands)
        var heard: [String] = []
        heard += spotter.newCommands(in: "Cosmo Shik, Cosmo shake", isFinal: false)
        heard += spotter.newCommands(in: "Cosmo Shake, Cosmo Shake.", isFinal: true)
        heard += spotter.newCommands(in: "Cosmo shake, Shake. Cosmo shake", isFinal: false)
        heard += spotter.newCommands(in: "Cosmo shake, Shake. Cosmo shake, Cosmo shake, shake", isFinal: false)
        heard += spotter.newCommands(in: "Cosmo Shake, Shake, Cosmo Shake, Cosmo Shake, Shake.", isFinal: true)
        #expect(heard == Array(repeating: "Shake", count: 7))
    }

    @Test func aFinalVersionSplitInTwoDoesNotCountTwice() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Okay Cosmo lay down come here", isFinal: false) == ["Down", "Come"])
        #expect(spotter.newCommands(in: "Okay, Cosmo, lay down.", isFinal: true) == [])
        #expect(spotter.newCommands(in: "Come here.", isFinal: true) == [])
    }

    @Test func aWordDroppedFromTheFinalVersionDoesNotHideTheNextCommand() {
        // IMG_2003: the quick guess heard "I smell' sit" at 0:20.9, the final version dropped
        // the sit, and the real "Sit" at 0:44 was then missed.
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "I smell' sit", isFinal: false) == ["Sit"])
        #expect(spotter.newCommands(in: "I smell... That's what I said.", isFinal: true) == [])
        #expect(spotter.newCommands(in: "Sit", isFinal: false) == ["Sit"])
    }

    @Test func matchesWholeWordsOnly() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "go play outside", isFinal: false) == [])
    }

    @Test func understandsCommonMishearings() {
        // From IMG_2003: "lay" was written as "layout", and "sit" as "set".
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "How's that layout?", isFinal: true) == ["Down"])
        #expect(spotter.newCommands(in: "Okay how's my set?", isFinal: true) == ["Sit"])
    }

    @Test func layDownIsOneCommandNotTwo() {
        var spotter = CommandSpotter(commands: commands)
        #expect(spotter.newCommands(in: "Cosmo lay down", isFinal: true) == ["Down"])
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
        let clock = TestClock()
        let session = TrainingSessionModel(now: { clock.now })
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .sitting)
        session.dogPostureChanged(to: nil)  // a moment the camera can't tell doesn't count
        #expect(session.awaited?.dogWasAlreadyInPosition == true)
        session.dogPostureChanged(to: .standing)
        clock.advance(TrainingSessionModel.secondsToHold + 0.1)
        // Sitting again after standing up is the real thing, so it isn't flagged again.
        session.dogPostureChanged(to: .sitting)
        #expect(session.awaited?.dogWasAlreadyInPosition == false)
        clock.advance(TrainingSessionModel.secondsToHold + 0.1)
        #expect(session.countIfHeld(currentPosture: .sitting)?.commandName == "Sit")
    }

    @Test func panningAwayAndBackDoesntCountAPositionTheDogNeverLeft() {
        // Edward's bug clip at 0:49–0:54: Cosmo lay the whole time, but a moment's misread while
        // the phone panned cleared "already lying down", and lying again counted Down.
        let clock = TestClock()
        let session = TrainingSessionModel(now: { clock.now })
        session.heard("Down", expectedPosture: .lyingDown, currentPosture: .lyingDown)
        session.dogPostureChanged(to: nil)
        clock.advance(0.5)
        session.dogPostureChanged(to: .sitting)  // misread while panning
        clock.advance(0.2)
        session.dogPostureChanged(to: nil)
        clock.advance(1)
        session.dogPostureChanged(to: .lyingDown)  // pointing back at Cosmo
        clock.advance(1)
        #expect(session.countIfHeld(currentPosture: .lyingDown) == nil)
        #expect(session.awaited?.dogWasAlreadyInPosition == true)
    }

    @Test func aCommandSaidWhileThePhoneIsTiltedDoesntCountThePositionTheDogWasIn() {
        // Edward's bug clip at 0:35: Down said with the phone tilted, then levelled at Cosmo,
        // who was already lying.
        let clock = TestClock()
        let session = TrainingSessionModel(now: { clock.now })
        session.heard("Down", expectedPosture: .lyingDown, currentPosture: nil)
        clock.advance(1)
        session.dogPostureChanged(to: .lyingDown)
        clock.advance(1)
        #expect(session.countIfHeld(currentPosture: .lyingDown) == nil)
    }

    @Test func aCommandSaidWhileThePhoneIsTiltedStillCountsOnceTheDogReallyDoesIt() {
        let clock = TestClock()
        let session = TrainingSessionModel(now: { clock.now })
        session.heard("Down", expectedPosture: .lyingDown, currentPosture: nil)
        clock.advance(0.5)
        session.dogPostureChanged(to: .standing)  // phone levelled: Cosmo is standing
        clock.advance(1)
        session.dogPostureChanged(to: .lyingDown)  // and lies down
        clock.advance(TrainingSessionModel.secondsToHold + 0.1)
        #expect(session.countIfHeld(currentPosture: .lyingDown)?.commandName == "Down")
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

struct CameraFillTests {
    @Test func tallPictureInAWiderBoxFillsTheWidthAndCropsTopAndBottom() {
        // The live camera: a 9:16 picture in a box wider than 9:16.
        let box = CGRect(x: 0, y: 0, width: 360, height: 400)
        let picture = SkeletonOverlay.fillRect(for: CGSize(width: 720, height: 1280), in: box)
        #expect(picture.width == 360)
        #expect(picture.height == 640)
        // Centered, so equal amounts are cropped off the top and bottom.
        #expect(picture.minY == -120)
        #expect(picture.midY == box.midY)
    }

    // A 9:16 picture in a 360 x 400 box shows only y from 0.1875 to 0.8125 (Vision's 0...1,
    // bottom up); the rest is cropped off the top and bottom.
    private let box = CGRect(x: 0, y: 0, width: 360, height: 400)
    private let videoSize = CGSize(width: 720, height: 1280)

    private func dog(heights: [Double]) -> DogPose {
        let joints = Array(DogJoint.allCases.prefix(heights.count))
        return DogPose(joints: Dictionary(uniqueKeysWithValues: zip(joints, heights.map { CGPoint(x: 0.5, y: $0) })))
    }

    @Test func aDogInTheMiddleIsFullyOnScreen() {
        let share = SkeletonOverlay.shareOffScreen(of: dog(heights: [0.4, 0.5, 0.6]), videoSize: videoSize, box: box)
        #expect(share == 0)
    }

    @Test func aDogHangingOffTheBottomCountsTheHiddenPoints() {
        // Two of four points are below the visible part: exactly half, which shows the warning.
        let share = SkeletonOverlay.shareOffScreen(
            of: dog(heights: [0.5, 0.6, 0.1, 0.05]), videoSize: videoSize, box: box)
        #expect(share == 0.5)
        #expect(share >= CameraTrainingView.shareOffScreenForWarning)
    }

    @Test func oneStrayPointOffTheTopIsNotEnoughForTheWarning() {
        let share = SkeletonOverlay.shareOffScreen(
            of: dog(heights: [0.4, 0.5, 0.6, 0.9]), videoSize: videoSize, box: box)
        #expect(share == 0.25)
        #expect(share < CameraTrainingView.shareOffScreenForWarning)
    }

    @Test func aDogWithNoPointsIsNotOffScreen() {
        #expect(SkeletonOverlay.shareOffScreen(of: DogPose(joints: [:]), videoSize: videoSize, box: box) == 0)
    }
}

@MainActor
struct HelpTests {
    @Test func everyFeatureOnTheHomeScreenHasHelp() {
        // A first-time user should be able to find the goal of every screen.
        #expect(Set(HelpTopic.all.map(\.screen)) == Set(AppScreen.allCases))
    }

    @Test func everyHelpTopicSaysItsGoalAndHowToStart() {
        for topic in HelpTopic.all {
            #expect(!topic.goal.isEmpty)
            #expect(!topic.steps.isEmpty)
        }
    }
}

struct AutomaticCountingTests {
    let clock = TestClock()

    private func makeSession() -> TrainingSessionModel {
        TrainingSessionModel(now: { [clock] in clock.now })
    }

    @Test func theCameraCountsOnlyAfterThePositionHoldsHalfASecond() {
        let session = makeSession()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        session.dogPostureChanged(to: .sitting)
        clock.advance(0.3)
        #expect(session.countIfHeld(currentPosture: .sitting) == nil)
        clock.advance(0.3)
        let rep = session.countIfHeld(currentPosture: .sitting)
        #expect(rep?.commandName == "Sit")
        #expect(rep?.markedAutomatically == true)
        #expect(session.awaited == nil)
    }

    @Test func aFlickerIsNotCounted() {
        // IMG_2003 at 0:24.5: the label said "Lying down" for a moment while Cosmo sat.
        let session = makeSession()
        session.heard("Down", expectedPosture: .lyingDown, currentPosture: .standing)
        session.dogPostureChanged(to: .lyingDown)
        clock.advance(0.4)
        session.dogPostureChanged(to: .sitting)
        clock.advance(2)
        #expect(session.countIfHeld(currentPosture: .sitting) == nil)
        #expect(session.reps.isEmpty)
    }

    @Test func aDogAlreadyInPositionIsNeverCounted() {
        let session = makeSession()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .sitting)
        clock.advance(5)
        #expect(session.countIfHeld(currentPosture: .sitting) == nil)
    }

    @Test func aTapRightAfterTheCameraCountedIsTheSameRep() {
        // Edward's check: Cosmo sits, the camera counts it, then he taps + as well.
        let session = makeSession()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        session.dogPostureChanged(to: .sitting)
        clock.advance(1.1)
        session.countIfHeld(currentPosture: .sitting)
        clock.advance(1)
        #expect(session.markRepFromTap(for: "Sit") == nil)
        #expect(session.count(for: "Sit") == 1)
    }

    @Test func aTapForAnotherCommandOrMuchLaterStillCounts() {
        let session = makeSession()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        session.dogPostureChanged(to: .sitting)
        clock.advance(1.1)
        session.countIfHeld(currentPosture: .sitting)
        #expect(session.markRepFromTap(for: "Shake") != nil)
        clock.advance(6)
        #expect(session.markRepFromTap(for: "Sit") != nil)
        #expect(session.count(for: "Sit") == 2)
    }

    @Test func aTapBeforeTheCameraCountsEndsTheWaitSoNothingIsCountedTwice() {
        let session = makeSession()
        session.heard("Sit", expectedPosture: .sitting, currentPosture: .standing)
        session.markRepFromTap(for: "Sit")
        session.dogPostureChanged(to: .sitting)
        clock.advance(2)
        #expect(session.countIfHeld(currentPosture: .sitting) == nil)
        #expect(session.count(for: "Sit") == 1)
    }

    @Test func commandsTheCameraCantCheckAreNeverCountedByIt() {
        let session = makeSession()
        session.heard("Shake", expectedPosture: nil, currentPosture: nil)
        session.dogPostureChanged(to: .sitting)
        clock.advance(5)
        #expect(session.countIfHeld(currentPosture: .sitting) == nil)
    }
}
