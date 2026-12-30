import CoreGraphics
import Foundation
import Testing

@testable import pupjournal

/// Teach mode: the label buttons tapped while recording a training clip, and saving the clip.
struct TeachingLabelsTests {
    @Test func aPositionHoldsUntilTheNextTap() {
        var labels = TeachingLabels()
        labels.tapPosition(.sitting, at: 2)
        labels.tapPosition(.lyingDown, at: 10)
        #expect(labels.position(at: 1) == nil)
        #expect(labels.position(at: 5) == .sitting)
        #expect(labels.position(at: 12) == .lyingDown)
        #expect(labels.currentPosition == .lyingDown)
    }

    @Test func framesRightAroundAPositionChangeAreNotTrainedOn() {
        var labels = TeachingLabels()
        labels.tapPosition(.sitting, at: 0)
        labels.tapPosition(.lyingDown, at: 10)
        // Edward taps a moment after Cosmo lies down, so just before the tap may already be lying.
        #expect(labels.trainingPosition(at: 9.8) == nil)
        #expect(labels.trainingPosition(at: 10.2) == nil)
        #expect(labels.trainingPosition(at: 9) == .sitting)
        #expect(labels.trainingPosition(at: 11) == .lyingDown)
    }

    @Test func activitiesSwitchOnAndOffAlongsideAPosition() {
        var labels = TeachingLabels()
        labels.tapPosition(.lyingDown, at: 0)
        labels.toggleActivity("Chewing", at: 3)
        labels.toggleActivity("Sit", at: 4)
        labels.toggleActivity("Chewing", at: 8)
        #expect(labels.activities(at: 5) == ["Chewing", "Sit"])
        #expect(labels.activities(at: 9) == ["Sit"])
        #expect(labels.position(at: 5) == .lyingDown)
    }

    @Test func undoingAPositionMakesThatStretchUnclear() {
        var labels = TeachingLabels()
        labels.tapPosition(.sitting, at: 0)
        labels.tapPosition(.standing, at: 5)
        #expect(labels.undo() == "Standing")
        // Cosmo had already moved, so it doesn't go back to Sitting either.
        #expect(labels.position(at: 7) == nil)
        #expect(labels.position(at: 3) == .sitting)
    }

    @Test func undoingAnActivityIsAsIfItWasNeverTapped() {
        var labels = TeachingLabels()
        labels.tapPosition(.sitting, at: 0)
        labels.toggleActivity("Chewing", at: 2)
        #expect(labels.undo() == "Chewing")
        #expect(labels.activities(at: 5).isEmpty)
        #expect(labels.position(at: 5) == .sitting)
    }

    @Test func undoWalksBackOneTapAtATimeUntilNothingIsLeft() {
        var labels = TeachingLabels()
        labels.tapPosition(.sitting, at: 0)
        labels.toggleActivity("Walking", at: 1)
        #expect(labels.undo() == "Walking")
        #expect(labels.undo() == "Sitting")
        #expect(!labels.canUndo)
        #expect(labels.undo() == nil)
    }

    @Test func theSummaryAddsUpEachLabelsTime() {
        var labels = TeachingLabels()
        labels.tapPosition(.sitting, at: 0)
        labels.toggleActivity("Chewing", at: 10)
        labels.tapPosition(nil, at: 30)
        labels.tapPosition(.lyingOnSide, at: 32)
        #expect(labels.summary(duration: 40) == "Sitting 30 s · Chewing 30 s · On side 8 s")
        #expect(TeachingLabels().summary(duration: 10) == "Nothing labeled")
    }

    @Test func labelsOnForEquallyLongStayInTheOrderTheyCameOn() {
        var labels = TeachingLabels()
        labels.tapPosition(.standing, at: 0)
        labels.toggleActivity("Walking", at: 0)
        labels.toggleActivity("Chewing", at: 0)
        labels.tapPosition(.sitting, at: 10)
        labels.toggleActivity("Walking", at: 10)
        labels.toggleActivity("Chewing", at: 10)
        labels.toggleActivity("Sit", at: 10)
        #expect(labels.summary(duration: 20) == "Standing 10 s · Chewing 10 s · Walking 10 s · Sitting 10 s · Sit 10 s")
    }
}

struct TrainingClipStoreTests {
    @Test func aSavedClipComesBackWithItsSkeletonsAndLabels() throws {
        var labels = TeachingLabels()
        labels.tapPosition(.lyingOnSide, at: 0)
        let dog = DogPose(joints: [.nose: CGPoint(x: 0.25, y: 0.5), .neck: CGPoint(x: 0.3, y: 0.45)])
        var sample = TrainingClipSample(time: 1, tiltDown: 60, aspectRatio: 16.0 / 9, dog: dog)
        sample.position = labels.trainingPosition(at: 1)
        let clip = TrainingClip(id: UUID(), date: .now, duration: 2, labels: labels, samples: [sample])
        try TrainingClipStore.save(clip)
        defer { TrainingClipStore.delete(clip.id) }

        let loaded = try #require(TrainingClipStore.all().first { $0.id == clip.id })
        #expect(loaded.labels == labels)
        #expect(loaded.samples.first?.position == .lyingOnSide)
        #expect(loaded.samples.first?.tiltDown == 60)
        #expect(loaded.samples.first?.dog?.joints[.nose] == CGPoint(x: 0.25, y: 0.5))
    }

    @Test func aDeletedClipIsGone() throws {
        let clip = TrainingClip(id: UUID(), date: .now, duration: 1, labels: TeachingLabels(), samples: [])
        try TrainingClipStore.save(clip)
        TrainingClipStore.delete(clip.id)
        #expect(!TrainingClipStore.all().contains { $0.id == clip.id })
    }
}
