import CoreGraphics
import CoreVideo
import Testing

@testable import pupjournal

/// Checks that the app follows only the dog the user chose, as in the two-dog clip IMG_1902.
struct DogTrackerTests {
    static let apricot = CoatColor(red: 0.67, green: 0.54, blue: 0.38)
    static let merle = CoatColor(red: 0.50, green: 0.45, blue: 0.40)

    /// A small dog centered at (x, y) in Vision coordinates.
    private func dog(at x: Double, _ y: Double, coat: CoatColor? = apricot) -> DogPose {
        DogPose(
            joints: [.neck: CGPoint(x: x - 0.04, y: y), .tailTop: CGPoint(x: x + 0.04, y: y)],
            coatColor: coat)
    }

    private func frames(_ dogsPerFrame: [[DogPose]]) -> [PoseFrame] {
        dogsPerFrame.enumerated().map { index, dogs in PoseFrame(time: Double(index) / 10, dogs: dogs) }
    }

    private func centerX(_ tracked: TrackedDog) -> Double? {
        guard case .found(let pose) = tracked else { return nil }
        return pose.center.map { Double($0.x) }
    }

    @Test func tapPicksTheDogUnderTheFinger() {
        let frame = PoseFrame(time: 0, dogs: [dog(at: 0.3, 0.5), dog(at: 0.7, 0.5, coat: Self.merle)])
        #expect(DogTracker.dogIndex(nearestTo: CGPoint(x: 0.31, y: 0.5), in: frame) == 0)
        #expect(DogTracker.dogIndex(nearestTo: CGPoint(x: 0.7, y: 0.52), in: frame) == 1)
    }

    @Test func tapFarFromEveryDogPicksNothing() {
        let frame = PoseFrame(time: 0, dogs: [dog(at: 0.3, 0.5)])
        #expect(DogTracker.dogIndex(nearestTo: CGPoint(x: 0.9, y: 0.95), in: frame) == nil)
    }

    @Test func followsTheChosenDogWhileAnotherDogStaysClose() {
        // The other dog trails just behind, so it is always nearer the chosen dog's last position
        // than the chosen dog itself is; only the coat color tells them apart.
        let clip = frames((0..<6).map { step in
            let x = 0.3 + Double(step) * 0.03
            return [dog(at: x - 0.02, 0.5, coat: Self.merle), dog(at: x, 0.5)]
        })
        let tracked = DogTracker.follow(1, from: 0, in: clip)
        let expected = (0..<6).map { 0.3 + Double($0) * 0.03 }
        for (tracked, x) in zip(tracked, expected) {
            #expect(abs((centerX(tracked) ?? -1) - x) < 0.001)
        }
    }

    @Test func holdsThenReportsLostInsteadOfSwitchingDogs() {
        // The chosen dog disappears; only the other dog stays in view, right next to where it was.
        let clip = frames([[dog(at: 0.5, 0.5)]] + Array(repeating: [dog(at: 0.52, 0.5, coat: Self.merle)], count: 5))
        let tracked = DogTracker.follow(0, from: 0, in: clip)
        let states = tracked.dropFirst().map { state -> String in
            switch state {
            case .found: "found"
            case .holding: "holding"
            case .lost: "lost"
            }
        }
        #expect(states == ["holding", "holding", "holding", "lost", "lost"])
    }

    @Test func picksTheDogBackUpWhenItReturns() {
        let clip = frames([[dog(at: 0.5, 0.5)], [], [dog(at: 0.53, 0.5)]])
        let tracked = DogTracker.follow(0, from: 0, in: clip)
        #expect(centerX(tracked[2]) != nil)
    }

    @Test func doesNotTrustADogWithNoCoatAfterLosingTheChosenOne() {
        // With no coat color to compare, a dog nearby could be either dog, so it is not followed.
        let clip = frames([[dog(at: 0.5, 0.5)], [], [dog(at: 0.55, 0.5, coat: nil)]])
        let tracked = DogTracker.follow(0, from: 0, in: clip)
        #expect(centerX(tracked[2]) == nil)
    }

    @Test func followsBackwardFromTheChosenMoment() {
        let clip = frames([[dog(at: 0.4, 0.5)], [dog(at: 0.43, 0.5)], [dog(at: 0.46, 0.5)]])
        let tracked = DogTracker.follow(0, from: 2, in: clip)
        #expect(abs((centerX(tracked[0]) ?? -1) - 0.4) < 0.001)
    }
}

/// Following the chosen dog in the live camera, where it can leave the picture and come back.
struct LiveDogTrackerTests {
    static let cosmo = DogTrackerTests.apricot
    /// A dark dog, clearly a different coat from Cosmo's.
    static let otherDog = CoatColor(red: 0.20, green: 0.20, blue: 0.22)
    /// More frames than the tracker holds a missed dog for, so it counts as lost.
    static let framesToLoseADog = LiveDogTracker.framesToHold + 5

    /// A dog centered at (x, y) in Vision coordinates, with `jointCount` joints (at least 2).
    private func dog(at x: Double, _ y: Double = 0.5, coat: CoatColor? = cosmo, jointCount: Int = 12) -> DogPose {
        var joints: [DogJoint: CGPoint] = [.neck: CGPoint(x: x - 0.04, y: y), .tailTop: CGPoint(x: x + 0.04, y: y)]
        for joint in DogJoint.allCases where joints.count < jointCount && joints[joint] == nil {
            joints[joint] = CGPoint(x: x, y: y - 0.02)
        }
        return DogPose(joints: joints, coatColor: coat)
    }

    private func isFound(_ tracked: TrackedDog, at x: Double) -> Bool {
        guard case .found(let pose) = tracked, let center = pose.center else { return false }
        return abs(center.x - x) < 0.001
    }

    private func isLost(_ tracked: TrackedDog) -> Bool {
        if case .lost = tracked { true } else { false }
    }

    @Test func followsTheChosenDogWhileAnotherDogWalksBy() {
        var tracker = LiveDogTracker(chosen: dog(at: 0.3))
        for step in 0..<10 {
            let cosmoX = 0.3 + 0.01 * Double(step), otherX = 0.6 - 0.02 * Double(step)
            let tracked = tracker.update(with: [dog(at: otherX, coat: Self.otherDog), dog(at: cosmoX)])
            #expect(isFound(tracked, at: cosmoX))
        }
    }

    @Test func aDifferentLookingDogDoesntTakeOverWhileTheChosenOneIsOutOfView() {
        var tracker = LiveDogTracker(chosen: dog(at: 0.3))
        var last = tracker.update(with: [dog(at: 0.3)])
        // Cosmo leaves; the other dog walks right where he was.
        for _ in 0..<Self.framesToLoseADog { last = tracker.update(with: [dog(at: 0.3, coat: Self.otherDog)]) }
        #expect(isLost(last))
        #expect(!tracker.cantTellWhichDog)
    }

    @Test func keepsTheDogThroughHalfASecondOfVisionMissingIt() {
        // In IMG_2281 Vision often missed Cosmo for several frames while he was in plain view.
        var tracker = LiveDogTracker(chosen: dog(at: 0.3))
        for _ in 0..<7 {
            guard case .holding = tracker.update(with: []) else {
                Issue.record("A dog missed for under a second should be held, not lost")
                return
            }
        }
        #expect(isFound(tracker.update(with: [dog(at: 0.32)]), at: 0.32))
    }

    @Test func followsTheDogWhenPanningMovesItAcrossThePicture() {
        // A handheld phone swinging round moves the dog far between frames; it is still the only
        // dog that looks like the chosen one.
        var tracker = LiveDogTracker(chosen: dog(at: 0.2))
        #expect(isFound(tracker.update(with: [dog(at: 0.75), dog(at: 0.1, coat: Self.otherDog)]), at: 0.75))
    }

    @Test func aPieceOfSkeletonIsntTakenForTheDog() {
        // Vision sometimes reports two or three joints of a dog as another dog.
        var tracker = LiveDogTracker(chosen: dog(at: 0.3))
        guard case .holding = tracker.update(with: [dog(at: 0.31, jointCount: 2)]) else {
            Issue.record("Two joints shouldn't count as the dog")
            return
        }
    }

    @Test func findsTheChosenDogAgainByItsCoatWhenItComesBack() {
        var tracker = LiveDogTracker(chosen: dog(at: 0.2))
        for _ in 0..<Self.framesToLoseADog { _ = tracker.update(with: [dog(at: 0.6, coat: Self.otherDog)]) }
        // Back in view on the far side of the picture, far from where he left.
        let tracked = tracker.update(with: [dog(at: 0.6, coat: Self.otherDog), dog(at: 0.85)])
        #expect(isFound(tracked, at: 0.85))
    }

    @Test func asksForATapWhenTwoDogsLookLikeTheChosenOne() {
        var tracker = LiveDogTracker(chosen: dog(at: 0.2))
        for _ in 0..<Self.framesToLoseADog { _ = tracker.update(with: []) }
        let tracked = tracker.update(with: [dog(at: 0.5), dog(at: 0.8)])
        #expect(isLost(tracked))
        #expect(tracker.cantTellWhichDog)
    }

    @Test func asksForATapWhenTheChosenDogsCoatCouldntBeRead() {
        var tracker = LiveDogTracker(chosen: dog(at: 0.2, coat: nil))
        for _ in 0..<Self.framesToLoseADog { _ = tracker.update(with: []) }
        #expect(isLost(tracker.update(with: [dog(at: 0.7)])))
        #expect(tracker.cantTellWhichDog)
    }
}

/// Coat colors read from live camera frames, which arrive blue first.
struct LiveFramePixelsTests {
    @Test func readsTheRightColorFromACameraFrame() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 40, 40, kCVPixelFormatType_32BGRA, nil, &buffer)
        let frame = try #require(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        let base = try #require(CVPixelBufferGetBaseAddress(frame)).assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(frame)
        for y in 0..<40 {
            for x in 0..<40 {
                // An orange coat: lots of red, some green, little blue.
                let pixel = base + y * bytesPerRow + x * 4
                pixel[0] = 30; pixel[1] = 120; pixel[2] = 220; pixel[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(frame, [])

        let color = try #require(FramePixels(bgra: frame)?.averageColor(around: [CGPoint(x: 0.5, y: 0.5)]))
        #expect(abs(color.red - 220.0 / 255) < 0.01)
        #expect(abs(color.green - 120.0 / 255) < 0.01)
        #expect(abs(color.blue - 30.0 / 255) < 0.01)
    }
}
