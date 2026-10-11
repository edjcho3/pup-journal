import CoreGraphics
import SwiftUI
import Vision

/// Body parts we group joints into, each drawn in its own color.
enum BodyPart: CaseIterable, Sendable {
    case tail, ears, face, frontLegs, backLegs

    var name: String {
        switch self {
        case .tail: "Tail"
        case .ears: "Ears"
        case .face: "Eyes & nose"
        case .frontLegs: "Front legs"
        case .backLegs: "Back legs"
        }
    }

    var color: Color {
        switch self {
        case .tail: .red
        case .ears: .yellow
        case .face: .cyan
        case .frontLegs: .green
        case .backLegs: .purple
        }
    }
}

/// One of the 25 points Vision can find on a dog.
nonisolated enum DogJoint: CaseIterable, Hashable, Sendable {
    case leftEarTop, leftEarMiddle, leftEarBottom
    case rightEarTop, rightEarMiddle, rightEarBottom
    case leftEye, rightEye, nose, neck
    case leftFrontElbow, leftFrontKnee, leftFrontPaw
    case rightFrontElbow, rightFrontKnee, rightFrontPaw
    case leftBackElbow, leftBackKnee, leftBackPaw
    case rightBackElbow, rightBackKnee, rightBackPaw
    case tailTop, tailMiddle, tailBottom

    /// The body part this joint belongs to, or nil for the neck, which only joins lines.
    var bodyPart: BodyPart? {
        switch self {
        case .leftEarTop, .leftEarMiddle, .leftEarBottom, .rightEarTop, .rightEarMiddle, .rightEarBottom: .ears
        case .leftEye, .rightEye, .nose: .face
        case .neck: nil
        case .leftFrontElbow, .leftFrontKnee, .leftFrontPaw, .rightFrontElbow, .rightFrontKnee, .rightFrontPaw:
            .frontLegs
        case .leftBackElbow, .leftBackKnee, .leftBackPaw, .rightBackElbow, .rightBackKnee, .rightBackPaw: .backLegs
        case .tailTop, .tailMiddle, .tailBottom: .tail
        }
    }

    var visionName: VNAnimalBodyPoseObservation.JointName {
        switch self {
        case .leftEarTop: .leftEarTop
        case .leftEarMiddle: .leftEarMiddle
        case .leftEarBottom: .leftEarBottom
        case .rightEarTop: .rightEarTop
        case .rightEarMiddle: .rightEarMiddle
        case .rightEarBottom: .rightEarBottom
        case .leftEye: .leftEye
        case .rightEye: .rightEye
        case .nose: .nose
        case .neck: .neck
        case .leftFrontElbow: .leftFrontElbow
        case .leftFrontKnee: .leftFrontKnee
        case .leftFrontPaw: .leftFrontPaw
        case .rightFrontElbow: .rightFrontElbow
        case .rightFrontKnee: .rightFrontKnee
        case .rightFrontPaw: .rightFrontPaw
        case .leftBackElbow: .leftBackElbow
        case .leftBackKnee: .leftBackKnee
        case .leftBackPaw: .leftBackPaw
        case .rightBackElbow: .rightBackElbow
        case .rightBackKnee: .rightBackKnee
        case .rightBackPaw: .rightBackPaw
        case .tailTop: .tailTop
        case .tailMiddle: .tailMiddle
        case .tailBottom: .tailBottom
        }
    }

    /// Pairs of joints joined by a line when drawing the skeleton.
    static let skeletonLines: [(DogJoint, DogJoint)] = [
        (.nose, .neck), (.neck, .tailTop), (.tailTop, .tailMiddle), (.tailMiddle, .tailBottom),
        (.leftEarBottom, .leftEarMiddle), (.leftEarMiddle, .leftEarTop),
        (.rightEarBottom, .rightEarMiddle), (.rightEarMiddle, .rightEarTop),
        (.neck, .leftFrontElbow), (.leftFrontElbow, .leftFrontKnee), (.leftFrontKnee, .leftFrontPaw),
        (.neck, .rightFrontElbow), (.rightFrontElbow, .rightFrontKnee), (.rightFrontKnee, .rightFrontPaw),
        (.tailTop, .leftBackElbow), (.leftBackElbow, .leftBackKnee), (.leftBackKnee, .leftBackPaw),
        (.tailTop, .rightBackElbow), (.rightBackElbow, .rightBackKnee), (.rightBackKnee, .rightBackPaw),
    ]
}

/// The joints found on one dog in one frame.
/// Points are normalized (0...1) with the origin at the bottom left, as Vision reports them.
nonisolated struct DogPose: Sendable {
    let joints: [DogJoint: CGPoint]
    /// The color of the dog's body, when it could be sampled.
    var coatColor: CoatColor? = nil

    /// The smallest rectangle containing every joint found.
    var bounds: CGRect? {
        let points = joints.values
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
            let minY = points.map(\.y).min(), let maxY = points.map(\.y).max()
        else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Where the dog is: the middle of its body if found, otherwise the middle of its joints.
    var center: CGPoint? {
        let points = bodyPoints.isEmpty ? Array(joints.values) : bodyPoints
        guard !points.isEmpty else { return nil }
        let count = Double(points.count)
        return CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
    }

    /// Points on the dog's torso, where the coat color is least likely to be mixed with background.
    var bodyPoints: [CGPoint] {
        guard let neck = joints[.neck] else { return [joints[.tailTop]].compactMap { $0 } }
        guard let tail = joints[.tailTop] else { return [neck] }
        // Five evenly spaced points along the back, from the neck to the base of the tail.
        return (0...4).map { step in
            let fraction = Double(step) / 4
            return CGPoint(x: neck.x + (tail.x - neck.x) * fraction, y: neck.y + (tail.y - neck.y) * fraction)
        }
    }
}

/// Every dog found in one sampled frame of a clip.
nonisolated struct PoseFrame: Sendable {
    let time: Double
    let dogs: [DogPose]
}

/// The result of analyzing a whole clip.
nonisolated struct ClipAnalysis: Sendable {
    let frames: [PoseFrame]
    let framesPerSecond: Double
    /// The upright size of the video, used to line the skeleton up with the picture.
    let videoSize: CGSize

    var framesWithDog: Int { frames.count { !$0.dogs.isEmpty } }

    /// The index of the sampled frame closest to a playback time.
    func frameIndex(at seconds: Double) -> Int? {
        guard !frames.isEmpty, seconds.isFinite else { return nil }
        let index = Int((seconds * framesPerSecond).rounded())
        return min(max(index, 0), frames.count - 1)
    }

    /// The sampled frame closest to a playback time.
    func frame(at seconds: Double) -> PoseFrame? {
        frameIndex(at: seconds).map { frames[$0] }
    }
}
