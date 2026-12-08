// PostureTraining: teaches the app's position model (sitting, lying down, standing) from
// Cosmo's skeleton in Edward's labeled clips, scores it fairly, and saves it into the app.
//
// It finds the skeleton in every labeled frame with the app's own DogPoseDetector and turns it
// into numbers with the app's own PostureFeatures, so the model learns from exactly what the
// live camera will give it. Then:
//   1. Fair score: each clip is read by a model trained on all the *other* clips, as if it were
//      a new video. Frames with no skeleton count as wrong.
//   2. Clips after --check are only read, never trained on (Edward's recordings of hard cases).
//   Training clips recorded in the app's Teach mode (--teach <folder of clip folders>) are trained
//   and scored like videos: their skeletons and labels were saved on the phone.
//   3. A model trained on every --train clip is saved to --model, and every labeled skeleton is
//      saved to --scoreboard for the app's tests.
//
// Labels: "position <from-seconds> <to-seconds> <standing|sitting|lyingDown>" lines (others ignored).
// Build (from the project folder):
//   swiftc -O Tools/PostureTraining/main.swift pupjournal/pupjournal/{PostureFeatures,DogPose,DogPoseDetector,CoatColor,TrainingClip}.swift -o build/PostureTraining
// Run: Tools/PostureTraining/train.sh

import AVFoundation
import CreateML
import Foundation
import TabularData
import Vision

let secondsBetweenFrames = 0.2
let positions = ["sitting", "lyingDown", "standing"]

struct LabeledClip {
    let video: URL
    let ranges: [(from: Double, to: Double, position: String)]
    var name: String { video.deletingPathExtension().lastPathComponent }
}

/// One labeled moment of a clip, and Cosmo's skeleton in it (nil when none was found).
struct LabeledFrame {
    let clip: String
    let time: Double
    let position: String
    let aspectRatio: Double
    let pose: DogPose?
    var features: [Double]? { pose.flatMap { PostureFeatures.values(of: $0, aspectRatio: aspectRatio) } }
}

func readLabels(_ path: String) throws -> [(from: Double, to: Double, position: String)] {
    try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").compactMap { line in
        let parts = line.split(separator: " ").map(String.init)
        guard parts.first == "position" else { return nil }
        guard parts.count == 4, let from = Double(parts[1]), let to = Double(parts[2]), from < to,
            positions.contains(parts[3])
        else {
            print("Can't read label line in \(path): \(line)")
            exit(1)
        }
        return (from, to, parts[3])
    }
}

var trainClips: [LabeledClip] = []
var checkClips: [LabeledClip] = []
var teachFolders: [URL] = []
var modelFile: URL?
var scoreboardFile: URL?
do {
    var arguments = Array(CommandLine.arguments.dropFirst())
    var addingToCheck = false
    while !arguments.isEmpty {
        let first = arguments.removeFirst()
        switch first {
        case "--train": addingToCheck = false
        case "--check": addingToCheck = true
        case "--model" where !arguments.isEmpty: modelFile = URL(fileURLWithPath: arguments.removeFirst())
        case "--scoreboard" where !arguments.isEmpty: scoreboardFile = URL(fileURLWithPath: arguments.removeFirst())
        case "--teach" where !arguments.isEmpty: teachFolders.append(URL(fileURLWithPath: arguments.removeFirst()))
        default:
            guard !arguments.isEmpty else { break }
            let clip = LabeledClip(video: URL(fileURLWithPath: first), ranges: try readLabels(arguments.removeFirst()))
            if addingToCheck { checkClips.append(clip) } else { trainClips.append(clip) }
        }
    }
}
guard trainClips.count >= 2 else {
    print("Usage: PostureTraining --train <clip> <labels> ... [--check <clip> <labels> ...] [--model <file>] [--scoreboard <file>]")
    exit(1)
}

// MARK: - Finding Cosmo's skeleton in each labeled frame

/// Follows Cosmo when other dogs are in view: the dog nearest where he was a moment ago, or, with
/// no recent sighting, the dog nearest the middle, since Edward keeps Cosmo in the middle.
struct CosmoFollower {
    static let secondsRemembered = 1.0
    private var last: (center: CGPoint, time: Double)?

    mutating func pick(from dogs: [DogPose], at time: Double) -> DogPose? {
        let readable = dogs.filter { $0.joints.count >= PostureFeatures.minimumJoints && $0.center != nil }
        let target = last.flatMap { time - $0.time <= Self.secondsRemembered ? $0.center : nil } ?? CGPoint(x: 0.5, y: 0.5)
        func distance(_ dog: DogPose) -> Double { hypot(dog.center!.x - target.x, dog.center!.y - target.y) }
        guard let chosen = readable.min(by: { distance($0) < distance($1) }) else { return nil }
        last = (chosen.center!, time)
        return chosen
    }
}

func labeledFrames(of clip: LabeledClip) async throws -> [LabeledFrame] {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.video))
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    // About the size of the live camera's frames.
    generator.maximumSize = CGSize(width: 1280, height: 1280)
    var follower = CosmoFollower()
    var frames: [LabeledFrame] = []
    for range in clip.ranges {
        for time in stride(from: range.from, through: range.to, by: secondsBetweenFrames) {
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            let dogs = try DogPoseDetector.detectDogs(using: VNImageRequestHandler(cgImage: image), pixels: nil)
            frames.append(LabeledFrame(
                clip: clip.name, time: time, position: range.position,
                aspectRatio: Double(image.height) / Double(image.width), pose: follower.pick(from: dogs, at: time)))
        }
    }
    return frames
}

print("1. FINDING COSMO'S SKELETON in each labeled frame (one every \(secondsBetweenFrames) s)")
var framesByClip: [String: [LabeledFrame]] = [:]
for clip in trainClips + checkClips {
    let frames = try await labeledFrames(of: clip)
    framesByClip[clip.name] = frames
    print("   \(clip.name): \(frames.count) frames, skeleton in \(frames.count { $0.features != nil })")
}

/// The labeled moments of a Teach-mode clip, about as far apart as the video frames
/// (`secondsBetweenFrames`), so a clip filmed at 30 frames a second doesn't count six times over.
/// On his side counts as lying down (Edward, 2026-12-08). Tug crouch and hind legs aren't
/// positions the reader knows yet, so they're left out.
func teachFrames(of clip: TrainingClip, name: String) -> [LabeledFrame] {
    var frames: [LabeledFrame] = []
    var lastTime = -Double.infinity
    for sample in clip.samples {
        guard let taught = sample.position, sample.time - lastTime >= secondsBetweenFrames else { continue }
        let position = taught == .lyingOnSide ? "lyingDown" : taught.rawValue
        guard positions.contains(position) else { continue }
        lastTime = sample.time
        frames.append(LabeledFrame(
            clip: name, time: sample.time, position: position, aspectRatio: sample.aspectRatio, pose: sample.dog))
    }
    return frames
}

/// Clip names to train on: the videos after --train, then each Teach-mode clip.
var trainNames = trainClips.map(\.name)
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601
for folder in teachFolders {
    let clipFolders = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    for clipFolder in clipFolders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        guard let data = try? Data(contentsOf: clipFolder.appendingPathComponent("clip.json")) else { continue }
        let clip = try decoder.decode(TrainingClip.self, from: data)
        let name = "teach-" + clip.id.uuidString.prefix(8)
        let frames = teachFrames(of: clip, name: name)
        guard !frames.isEmpty else { continue }
        framesByClip[name] = frames
        trainNames.append(name)
        print("   \(name) (Teach, \(clip.summary)): \(frames.count) frames, skeleton in \(frames.count { $0.features != nil })")
    }
}

// MARK: - Training and scoring

func table(_ rows: [[Double]], labels: [String]? = nil) -> DataFrame {
    var table = DataFrame()
    for (index, name) in PostureFeatures.names.enumerated() {
        table.append(column: Column(name: name, contents: rows.map { $0[index] }))
    }
    if let labels { table.append(column: Column(name: "position", contents: labels)) }
    return table
}

/// A model trained on these frames' skeletons, each also mirrored.
func train(on frames: [LabeledFrame]) throws -> MLBoostedTreeClassifier {
    var rows: [[Double]] = []
    var labels: [String] = []
    for frame in frames {
        guard let features = frame.features else { continue }
        rows += [features, PostureFeatures.mirrored(features)]
        labels += [frame.position, frame.position]
    }
    return try MLBoostedTreeClassifier(
        trainingData: table(rows, labels: labels), targetColumn: "position", featureColumns: PostureFeatures.names,
        parameters: MLBoostedTreeClassifier.ModelParameters(validation: .none, maxDepth: 6, maxIterations: 200))
}

/// The model's reading of each frame (nil when no skeleton was found).
func readings(of frames: [LabeledFrame], by model: MLBoostedTreeClassifier) throws -> [String?] {
    let readable = frames.compactMap(\.features)
    guard !readable.isEmpty else { return frames.map { _ in nil } }
    var predicted = try model.predictions(from: table(readable)).makeIterator()
    return frames.map { $0.features == nil ? nil : predicted.next() as? String }
}

func score(_ name: String, _ frames: [LabeledFrame], _ read: [String?]) -> Int {
    let right = zip(frames, read).count { $0.position == $1 }
    let mixUps = Dictionary(grouping: zip(frames, read).filter { $0.position != $1 }) {
        "\($0.position) read as \($1 ?? "nothing (no skeleton)")"
    }.mapValues(\.count).sorted { $0.value > $1.value }.prefix(2).map { "\($1) × \($0)" }
    print(String(format: "   %@: %d of %d right (%.1f in 10)%@", name, right, frames.count,
        Double(right) / Double(max(frames.count, 1)) * 10, mixUps.isEmpty ? "" : "; " + mixUps.joined(separator: ", ")))
    return right
}

print("\n2. FAIR SCORE: each clip read by a model trained on the other clips")
var totalRight = 0
var totalFrames = 0
for name in trainNames {
    let held = framesByClip[name]!
    let model = try train(on: trainNames.filter { $0 != name }.flatMap { framesByClip[$0]! })
    totalRight += score(name, held, try readings(of: held, by: model))
    totalFrames += held.count
}
print(String(format: "\nRESULT: %d of %d frames right (%.1f in 10) on clips the model never saw. "
    + "The old hand-written rules: 3.1 in 10. Edward's target: 8 to 9 in 10.",
    totalRight, totalFrames, Double(totalRight) / Double(totalFrames) * 10))

let allTraining = trainNames.flatMap { framesByClip[$0]! }
let finalModel = try train(on: allTraining)
if !checkClips.isEmpty {
    print("\n3. CHECK CLIPS (never trained on), read by the model trained on every clip")
    for clip in checkClips {
        let frames = framesByClip[clip.name]!
        _ = score(clip.name, frames, try readings(of: frames, by: finalModel))
    }
}

if let modelFile {
    try finalModel.write(to: modelFile, metadata: MLModelMetadata(
        author: "Pup Journal (Tools/PostureTraining)",
        shortDescription: "Cosmo's position (sitting, lyingDown, standing) from his skeleton, "
            + "trained on \(allTraining.count) labeled frames from \(trainNames.count) of Edward's clips."))
    print("\nSaved the model trained on every clip to \(modelFile.path)")
}

/// Every labeled skeleton, for the app's scoreboard test: joints rounded to 4 decimals.
struct ScoreboardFrame: Encodable {
    let clip: String
    let time: Double
    let position: String
    let aspectRatio: Double
    let joints: [String: [Double]]
}

if let scoreboardFile {
    func rounded(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }
    let saved = allTraining.compactMap { frame -> ScoreboardFrame? in
        guard let pose = frame.pose, frame.features != nil else { return nil }
        return ScoreboardFrame(
            clip: frame.clip, time: rounded(frame.time), position: frame.position, aspectRatio: rounded(frame.aspectRatio),
            joints: Dictionary(uniqueKeysWithValues: pose.joints.map { ("\($0.key)", [rounded($0.value.x), rounded($0.value.y)]) }))
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(saved).write(to: scoreboardFile)
    print("Saved \(saved.count) labeled skeletons to \(scoreboardFile.path)")
}
