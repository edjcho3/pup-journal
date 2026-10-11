import AVFoundation
import CoreGraphics
import Vision

/// Finds dog skeletons in a video by sampling frames and running Vision's animal pose detection.
nonisolated enum ClipAnalyzer {
    static let framesPerSecond = 10.0
    /// Joints Vision is less sure about than this are left out.
    static let minimumConfidence: Float = 0.3

    /// Analyzes the whole clip off the main thread, reporting progress from 0 to 1.
    @concurrent
    static func analyze(
        _ videoURL: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> ClipAnalysis {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true  // iPhone video is stored sideways
        generator.maximumSize = CGSize(width: 960, height: 960)
        let tolerance = CMTime(seconds: 0.5 / framesPerSecond, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let frameCount = max(1, Int(duration * framesPerSecond))
        var frames: [PoseFrame] = []
        var videoSize = CGSize.zero
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(index) / framesPerSecond, preferredTimescale: 600)
            let (image, _) = try await generator.image(at: time)
            videoSize = CGSize(width: image.width, height: image.height)
            frames.append(PoseFrame(time: time.seconds, dogs: try detectDogs(in: image)))
            progress(Double(index + 1) / Double(frameCount))
        }
        return ClipAnalysis(frames: frames, framesPerSecond: framesPerSecond, videoSize: videoSize)
    }

    static func detectDogs(in image: CGImage) throws -> [DogPose] {
        let request = VNDetectAnimalBodyPoseRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let pixels = FramePixels(image)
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
