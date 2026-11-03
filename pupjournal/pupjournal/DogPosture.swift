import CoreGraphics
import Foundation

/// The body position the app can recognize from a dog's skeleton.
nonisolated enum DogPosture: String, CaseIterable, Sendable {
    case standing, sitting, lyingDown

    var label: String {
        switch self {
        case .standing: "Standing"
        case .sitting: "Sitting"
        case .lyingDown: "Lying down"
        }
    }

    /// For sentences like "Cosmo is already sitting".
    var inSentence: String {
        switch self {
        case .standing: "standing"
        case .sitting: "sitting"
        case .lyingDown: "lying down"
        }
    }
}

/// Measurements of one pose that tell standing, sitting and lying down apart. Heights and
/// lengths are in the same units across and up the picture, so a tall portrait video doesn't
/// stretch them.
nonisolated struct PostureMeasurements: Equatable, Sendable {
    /// How steeply the back rises from the base of the tail to the neck, in degrees.
    /// Sitting dogs hold their back steep; standing and lying dogs keep it nearly level.
    let backTilt: Double
    /// Height of the base of the tail above the back paws, divided by the back's length.
    let rearHeight: Double
    /// Height of the neck above the front paws, divided by the back's length.
    let frontHeight: Double
    /// How far the front paws reach out ahead of the neck, divided by the back's length.
    /// Lying dogs stretch their front legs forward; sitting dogs keep them under the chest.
    let frontReach: Double
}

nonisolated enum PostureReader {
    /// Measures a pose, or returns nil when the parts needed aren't visible (for example when
    /// the dog faces the camera and its back can't be seen).
    /// `aspectRatio` is the video's height divided by its width.
    static func measurements(of pose: DogPose, aspectRatio: Double) -> PostureMeasurements? {
        func point(_ joint: DogJoint) -> CGPoint? {
            pose.joints[joint].map { CGPoint(x: $0.x, y: $0.y * aspectRatio) }
        }
        func middle(_ joints: [DogJoint]) -> CGPoint? {
            let points = joints.compactMap(point)
            guard !points.isEmpty else { return nil }
            return CGPoint(
                x: points.map(\.x).reduce(0, +) / Double(points.count), y: points.map(\.y).reduce(0, +) / Double(points.count))
        }
        // A fluffy dog's tail base is often hidden; the hips (tops of the back legs) sit at
        // nearly the same spot.
        guard let neck = point(.neck), let tail = point(.tailTop) ?? middle([.leftBackElbow, .rightBackElbow]) else {
            return nil
        }
        let backLength = hypot(neck.x - tail.x, neck.y - tail.y)
        guard backLength > 0.02 else { return nil }
        let backPaws = [DogJoint.leftBackPaw, .rightBackPaw, .leftBackKnee, .rightBackKnee].compactMap(point)
        let frontPaws = [DogJoint.leftFrontPaw, .rightFrontPaw, .leftFrontKnee, .rightFrontKnee].compactMap(point)
        guard let lowestBack = backPaws.map(\.y).min(), let lowestFront = frontPaws.min(by: { $0.y < $1.y }) else {
            return nil
        }
        // "Ahead" is the direction from the tail to the neck.
        let facing: Double = neck.x >= tail.x ? 1 : -1
        return PostureMeasurements(
            backTilt: atan2(neck.y - tail.y, abs(neck.x - tail.x)) * 180 / .pi,
            rearHeight: (tail.y - lowestBack) / backLength,
            frontHeight: (neck.y - lowestFront.y) / backLength,
            frontReach: (lowestFront.x - neck.x) * facing / backLength)
    }
}

nonisolated extension PostureReader {
    /// Reads the posture from measurements, using limits tuned on Edward's side-view clip
    /// IMG_2003 against his own timeline of when Cosmo sat and lay down.
    static func posture(from measured: PostureMeasurements) -> DogPosture {
        if measured.rearHeight >= 0.45 { return .standing }  // hips well above the paws
        if measured.frontHeight >= 0.75 { return .sitting }  // chest held high on straight front legs
        if measured.frontHeight < 0.6 { return .lyingDown }  // chest near the ground
        // In between: a dog lying with its head up stretches its front legs forward.
        return measured.frontReach >= 0.25 ? .lyingDown : .sitting
    }

    static func posture(of pose: DogPose, aspectRatio: Double) -> DogPosture? {
        measurements(of: pose, aspectRatio: aspectRatio).map(posture(from:))
    }
}

/// Smooths frame-by-frame posture readings, so a dog moving between positions doesn't make
/// the label flicker: a posture is reported once most recent readings agree.
nonisolated struct PostureSmoother {
    /// How many recent readings to look at, and how many must agree.
    let window: Int
    let needed: Int
    private var recent: [DogPosture?] = []
    private(set) var current: DogPosture?

    /// About half a second at the app's 10 analyzed frames a second.
    init(window: Int = 5, needed: Int = 3) {
        self.window = window
        self.needed = needed
    }

    /// Adds one frame's reading (nil when the posture couldn't be read) and returns the
    /// steady posture, which stays the same until another posture takes over.
    @discardableResult
    mutating func add(_ reading: DogPosture?) -> DogPosture? {
        recent.append(reading)
        if recent.count > window { recent.removeFirst() }
        for posture in DogPosture.allCases where recent.count(where: { $0 == posture }) >= needed {
            current = posture
        }
        // Forget the posture once nothing has been readable for a whole window.
        if recent.count == window && recent.allSatisfy({ $0 == nil }) { current = nil }
        return current
    }
}

nonisolated extension ClipAnalysis {
    /// The steady posture in every frame of the clip, for `dogs` (one pose or none per frame).
    func steadyPostures(of dogs: [DogPose?]) -> [DogPosture?] {
        let aspect = videoSize.height / max(videoSize.width, 1)
        var smoother = PostureSmoother()
        return dogs.map { smoother.add($0.flatMap { PostureReader.posture(of: $0, aspectRatio: aspect) }) }
    }

    /// The dog with the most body parts found in each frame, when no dog has been chosen.
    var mainDogs: [DogPose?] {
        frames.map { $0.dogs.max { $0.joints.count < $1.joints.count } }
    }
}

/// How the live camera is angled at the dog, from the phone's motion sensors.
nonisolated enum CameraAngle {
    /// Positions are only read when the camera looks at the dog from about its own level:
    /// looking down from above hides the dog's back and legs (Edward's handheld clips).
    static let maximumTiltForPosture = 35.0

    /// How far the back camera points below level, in degrees: 0 when the phone stands
    /// upright, 90 when it lies flat looking at the floor. `gravityZ` is the part of gravity
    /// pointing out of the phone's screen, as the motion sensors report it.
    static func tiltDownDegrees(gravityZ: Double) -> Double {
        asin(max(-1, min(1, -gravityZ))) * 180 / .pi
    }

    static func canReadPosture(tiltDown: Double) -> Bool {
        abs(tiltDown) <= maximumTiltForPosture
    }
}
