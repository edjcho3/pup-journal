import CoreGraphics
import Vision

/// Runs Vision's animal pose detection on one image and turns the results into `DogPose`s.
/// Shared by video review and the live camera.
nonisolated enum DogPoseDetector {
    /// Joints Vision is less sure about than this are left out.
    static let minimumConfidence: Float = 0.3

    /// Finds every dog in the image the handler wraps. When `pixels` is given, each dog's
    /// coat color is sampled too, so the tracker can tell dogs apart.
    static func detectDogs(using handler: VNImageRequestHandler, pixels: FramePixels?) throws -> [DogPose] {
        let request = VNDetectAnimalBodyPoseRequest()
        try handler.perform([request])
        return (request.results ?? []).map { observation in
            let points = (try? observation.recognizedPoints(.all)) ?? [:]
            var joints: [DogJoint: CGPoint] = [:]
            for joint in DogJoint.allCases {
                if let point = points[joint.visionName], point.confidence >= minimumConfidence {
                    joints[joint] = point.location
                }
            }
            var pose = DogPose(joints: joints)
            pose.coatColor = pixels?.averageColor(around: pose.bodyPoints)
            return pose
        }
    }
}
