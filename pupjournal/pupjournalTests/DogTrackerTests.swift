import CoreGraphics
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
