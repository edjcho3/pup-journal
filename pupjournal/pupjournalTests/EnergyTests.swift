import CoreGraphics
import Foundation
import Testing

@testable import pupjournal

/// The live energy reading: Calm, Active or Very active from how much the skeleton moves.
struct EnergyTests {
    private let videoSize = CGSize(width: 1000, height: 1000)
    /// The live camera analyzes about 15 frames a second.
    private let secondsPerFrame = 1.0 / 15

    /// A dog standing side-on, with its legs swung `step` forward and back (0 = still).
    private func standingDog(legsSwungBy step: CGFloat = 0, without missing: DogJoint? = nil) -> DogPose {
        var joints: [DogJoint: CGPoint] = [
            .nose: CGPoint(x: 0.30, y: 0.30), .leftEye: CGPoint(x: 0.33, y: 0.27), .neck: CGPoint(x: 0.38, y: 0.38),
            .leftFrontElbow: CGPoint(x: 0.40, y: 0.50), .leftFrontKnee: CGPoint(x: 0.40 + step / 2, y: 0.60),
            .leftFrontPaw: CGPoint(x: 0.40 + step, y: 0.70), .rightFrontPaw: CGPoint(x: 0.42 - step, y: 0.70),
            .leftBackElbow: CGPoint(x: 0.65, y: 0.50), .leftBackKnee: CGPoint(x: 0.66 - step / 2, y: 0.60),
            .leftBackPaw: CGPoint(x: 0.66 - step, y: 0.70), .tailTop: CGPoint(x: 0.70, y: 0.40),
            .tailBottom: CGPoint(x: 0.85, y: 0.30),
        ]
        if let missing { joints[missing] = nil }
        return DogPose(joints: joints)
    }

    /// Feeds one second of frames to the meter and returns its last reading.
    private func reading(_ frame: (Int) -> DogPose?) -> EnergyLevel? {
        var meter = EnergyMeter()
        var level: EnergyLevel?
        for index in 0..<15 {
            level = meter.add(frame(index), videoSize: videoSize, at: Double(index) * secondsPerFrame)
        }
        return level
    }

    @Test func movementLevelsMatchWhatEdwardsClipsShowed() {
        #expect(EnergyLevel(movement: 0.3) == .calm)  // lying, standing still
        #expect(EnergyLevel(movement: 0.6) == .calm)  // fast head turn, tail wag
        #expect(EnergyLevel(movement: 1.0) == .active)  // walking
        #expect(EnergyLevel(movement: 1.4) == .veryActive)  // jumping
    }

    @Test func aDogStandingStillIsCalm() {
        #expect(reading { _ in standingDog() } == .calm)
    }

    @Test func aMissedJointDoesntMakeAStillDogLookActive() {
        // IMG_2307 at 0:12: Vision missed a few of Cosmo's joints for a frame, and the old
        // measure read that as movement. Here a joint at the skeleton's edge comes and goes
        // between the frames the meter compares (every other one).
        #expect(reading { $0 % 4 < 2 ? standingDog() : standingDog(without: .tailBottom) } == .calm)
        #expect(reading { $0 % 4 < 2 ? standingDog() : standingDog(without: .nose) } == .calm)
    }

    @Test func aDogMovingItsLegsIsNotCalm() {
        // The legs swing smoothly, as in a walk. (Swapping them every frame would look still,
        // since the meter compares every other frame.)
        let level = reading { standingDog(legsSwungBy: 0.2 * sin(Double($0))) }
        #expect(level == .active || level == .veryActive)
    }

    @Test func aDogSeenTooLittleGivesNoReading() {
        #expect(reading { $0 < 2 ? standingDog() : nil } == nil)
        var meter = EnergyMeter()
        for index in 0..<15 { meter.add(standingDog(), videoSize: videoSize, at: Double(index) * secondsPerFrame) }
        // Once the dog has been out of view for over a second, the old reading is gone.
        #expect(meter.add(nil, videoSize: videoSize, at: 2.5) == nil)
    }
}
