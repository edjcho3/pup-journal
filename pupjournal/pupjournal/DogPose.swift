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

    /// The sampled frame closest to a playback time.
    func frame(at seconds: Double) -> PoseFrame? {
        guard !frames.isEmpty, seconds.isFinite else { return nil }
        let index = Int((seconds * framesPerSecond).rounded())
        return frames[min(max(index, 0), frames.count - 1)]
    }
}
