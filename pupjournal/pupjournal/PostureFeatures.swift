import CoreGraphics
import Foundation

/// A dog's skeleton as the numbers the position model reads: each joint's place relative to the
/// middle of the skeleton, in units of the skeleton's size, so where the dog is in the picture
/// and how big it looks don't matter. Tools/PostureTraining uses this same code on Edward's
/// labeled clips, so the model learns from exactly the numbers the app gives it.
nonisolated enum PostureFeatures {
    /// Fewer joints than this is too little of a skeleton to judge a position from.
    static let minimumJoints = 5

    /// The model's inputs, in order: x, y and found (1, or 0 for a missing joint) for each joint.
    static let names: [String] = DogJoint.allCases.indices.flatMap { ["j\($0)x", "j\($0)y", "j\($0)found"] }

    /// The numbers for one skeleton, or nil when too few joints were found.
    /// `aspectRatio` is the picture's height divided by its width.
    static func values(of pose: DogPose, aspectRatio: Double) -> [Double]? {
        guard pose.joints.count >= minimumJoints else { return nil }
        // Same units across and up the picture, so a tall portrait video doesn't stretch the dog.
        let points = pose.joints.mapValues { CGPoint(x: $0.x, y: $0.y * aspectRatio) }
        let xs = points.values.map(\.x), ys = points.values.map(\.y)
        let middle = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
        let size = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!, 0.0001)
        return DogJoint.allCases.flatMap { joint -> [Double] in
            guard let point = points[joint] else { return [0, 0, 0] }
            return [(point.x - middle.x) / size, (point.y - middle.y) / size, 1]
        }
    }

    /// The same skeleton seen in a mirror: x flipped and left and right joints swapped. Training
    /// adds a mirrored copy of every skeleton, so a dog facing the other way reads the same.
    static func mirrored(_ values: [Double]) -> [Double] {
        let joints = DogJoint.allCases
        return joints.flatMap { joint -> [Double] in
            let source = joints.firstIndex(of: joint.mirrored)! * 3
            return [-values[source], values[source + 1], values[source + 2]]
        }
    }
}

nonisolated extension DogJoint {
    /// The joint on the other side of the body (the same joint for the nose, neck and tail).
    var mirrored: DogJoint {
        switch self {
        case .leftEarTop: .rightEarTop
        case .leftEarMiddle: .rightEarMiddle
        case .leftEarBottom: .rightEarBottom
        case .rightEarTop: .leftEarTop
        case .rightEarMiddle: .leftEarMiddle
        case .rightEarBottom: .leftEarBottom
        case .leftEye: .rightEye
        case .rightEye: .leftEye
        case .leftFrontElbow: .rightFrontElbow
        case .leftFrontKnee: .rightFrontKnee
        case .leftFrontPaw: .rightFrontPaw
        case .rightFrontElbow: .leftFrontElbow
        case .rightFrontKnee: .leftFrontKnee
        case .rightFrontPaw: .leftFrontPaw
        case .leftBackElbow: .rightBackElbow
        case .leftBackKnee: .rightBackKnee
        case .leftBackPaw: .rightBackPaw
        case .rightBackElbow: .leftBackElbow
        case .rightBackKnee: .leftBackKnee
        case .rightBackPaw: .leftBackPaw
        case .nose, .neck, .tailTop, .tailMiddle, .tailBottom: self
        }
    }
}
