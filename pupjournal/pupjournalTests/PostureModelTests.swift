import CoreGraphics
import Foundation
import Testing

@testable import pupjournal

/// The position model, scored against every labeled skeleton from Edward's clips
/// (LabeledSkeletons.json, saved by Tools/PostureTraining together with the model).
///
/// The model trained on these same frames, so this is not its fair score (that is 6.6 in 10 on
/// clips it never saw, which the training tool reports). What this catches is the app reading
/// skeletons differently from how the model learned them: joints in the wrong order, the picture's
/// shape left out, or the model missing from the app would all make the score collapse.
struct PostureModelTests {
    private struct LabeledSkeleton: Decodable {
        let clip: String
        let time: Double
        let position: String
        let aspectRatio: Double
        let joints: [String: [Double]]

        var pose: DogPose {
            var points: [DogJoint: CGPoint] = [:]
            for joint in DogJoint.allCases {
                if let point = joints["\(joint)"] { points[joint] = CGPoint(x: point[0], y: point[1]) }
            }
            return DogPose(joints: points)
        }
    }

    private final class BundleMarker {}

    private func labeledSkeletons() throws -> [LabeledSkeleton] {
        let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "LabeledSkeletons", withExtension: "json"))
        return try JSONDecoder().decode([LabeledSkeleton].self, from: Data(contentsOf: url))
    }

    @Test func theModelReadsEdwardsLabeledFramesTheWayItLearnedThem() throws {
        let skeletons = try labeledSkeletons()
        #expect(skeletons.count > 1000)
        for position in DogPosture.allCases {
            let labeled = skeletons.filter { $0.position == position.rawValue }
            let right = labeled.count { PostureReader.posture(of: $0.pose, aspectRatio: $0.aspectRatio) == position }
            // Over 9 in 10 of each position when the app reads them as the model was trained.
            #expect(Double(right) / Double(labeled.count) > 0.9, "\(position): \(right) of \(labeled.count)")
        }
    }

    @Test func aDogFacingTheOtherWayReadsTheSame() throws {
        // Every skeleton was also trained mirrored, so turning Cosmo around shouldn't change much.
        let skeletons = try labeledSkeletons()
        let same = skeletons.count { skeleton in
            let pose = skeleton.pose
            let turned = DogPose(joints: Dictionary(uniqueKeysWithValues: pose.joints.map { joint, point in
                (joint.mirrored, CGPoint(x: 1 - point.x, y: point.y))
            }))
            return PostureReader.posture(of: pose, aspectRatio: skeleton.aspectRatio)
                == PostureReader.posture(of: turned, aspectRatio: skeleton.aspectRatio)
        }
        #expect(Double(same) / Double(skeletons.count) > 0.9, "\(same) of \(skeletons.count)")
    }

    @Test func tooLittleOfASkeletonGivesNoPosition() {
        let face = DogPose(joints: [
            .nose: CGPoint(x: 0.5, y: 0.5), .leftEye: CGPoint(x: 0.48, y: 0.53), .rightEye: CGPoint(x: 0.52, y: 0.53),
        ])
        #expect(PostureReader.posture(of: face, aspectRatio: 1) == nil)
    }
}
