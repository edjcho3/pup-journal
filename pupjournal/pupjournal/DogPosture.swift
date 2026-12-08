import CoreGraphics
import CoreML
import Foundation
import Synchronization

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

/// Reads a dog's position from its skeleton with the model Tools/PostureTraining trained on
/// Edward's labeled clips (2026-12-08). It replaced hand-written rules (neck height, back tilt,
/// how far the front paws reach), which were tuned on one side-on clip and got 3.1 frames in 10
/// right across his clips; the model gets 6.6 in 10 on clips it never trained on.
nonisolated enum PostureReader {
    /// Loaded once. The lock lets the live camera and video review share it safely.
    private static let model = Mutex<MLModel?>(loadModel())

    private static func loadModel() -> MLModel? {
        guard let url = Bundle.main.url(forResource: "CosmoPosture", withExtension: "mlmodelc") else { return nil }
        return try? MLModel(contentsOf: url)
    }

    /// The position, or nil when too little of the skeleton was found to tell.
    /// `aspectRatio` is the video's height divided by its width.
    static func posture(of pose: DogPose, aspectRatio: Double) -> DogPosture? {
        guard let values = PostureFeatures.values(of: pose, aspectRatio: aspectRatio),
            let input = try? MLDictionaryFeatureProvider(
                dictionary: Dictionary(uniqueKeysWithValues: zip(PostureFeatures.names, values.map { NSNumber(value: $0) })))
        else { return nil }
        let label = model.withLock { model in
            (try? model?.prediction(from: input))?.featureValue(for: "position")?.stringValue
        }
        return label.flatMap(DogPosture.init(rawValue:))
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
    /// Positions aren't read when the camera points almost straight down at the dog, which
    /// hides its legs. Raised from 35 on 2026-12-08: the position model learned from Edward's
    /// handheld clips filmed from standing height, so looking down at the dog is fine.
    static let maximumTiltForPosture = 70.0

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
