// PostureModel: trains an image classifier that tells Cosmo's position (sitting, lying down,
// standing) from a picture of him, then tests it on clips it never trained on and reports how
// many frames it got right. Edward's finish line: 8 to 9 frames in 10 on a held-out clip.
//
// Labels use the same "position" lines as ClipCheck timelines (other lines are ignored):
//     position <from-seconds> <to-seconds> <standing|sitting|lyingDown>
//
// Build: swiftc -O Tools/PostureModel/main.swift -o build/PostureModel
// Run:   ./build/PostureModel --train TestClips/side/IMG_2003.MOV Tools/ClipCheck/timelines/IMG_2003.txt \
//            --test TestClips/training/IMG_1988.MOV Tools/PostureModel/labels/IMG_1988.txt
//
// Every labeled frame (one each `secondsBetweenFrames`) is searched for a dog with Vision, cut
// out around the dog, and saved under build/posture-model/<train|test>/<position>/, so the
// pictures the model learns from can be looked at. The trained model is saved as
// build/posture-model/CosmoPosture.mlmodel.

import AVFoundation
import CreateML
import Foundation
import ImageIO
import TabularData
import UniformTypeIdentifiers
import Vision

let secondsBetweenFrames = 0.25
let positions = ["sitting", "lyingDown", "standing"]
let outputFolder = URL(fileURLWithPath: "build/posture-model")

struct LabeledClip {
    let video: URL
    let ranges: [(from: Double, to: Double, position: String)]
    var name: String { video.deletingPathExtension().lastPathComponent }
}

/// One saved picture of the dog, with the position Edward labeled for that moment.
struct CroppedFrame {
    let clip: String
    let time: Double
    let position: String
    let file: URL
}

// MARK: - Reading the command line and the labels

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
var testClips: [LabeledClip] = []
/// Optional photos of other dogs to train on as well, in one subfolder per position.
var otherDogPhotos: URL?
do {
    var arguments = Array(CommandLine.arguments.dropFirst())
    var addingToTest = false
    while !arguments.isEmpty {
        let first = arguments.removeFirst()
        if first == "--train" { addingToTest = false; continue }
        if first == "--test" { addingToTest = true; continue }
        if first == "--joints" { continue }  // read below, where the model is chosen
        if first == "--photos", !arguments.isEmpty {
            otherDogPhotos = URL(fileURLWithPath: arguments.removeFirst())
            continue
        }
        guard !arguments.isEmpty else { break }
        let clip = LabeledClip(video: URL(fileURLWithPath: first), ranges: try readLabels(arguments.removeFirst()))
        if addingToTest { testClips.append(clip) } else { trainClips.append(clip) }
    }
}
guard !trainClips.isEmpty, !testClips.isEmpty else {
    print("Usage: PostureModel --train <clip> <labels> [...] --test <clip> <labels> [...] [--photos <folder>] [--joints]")
    exit(1)
}

// MARK: - Cutting the dog out of each labeled frame

/// Every dog Vision finds in the picture, as boxes 0...1 with the origin at the bottom left.
func dogBoxes(in image: CGImage) throws -> [CGRect] {
    let request = VNRecognizeAnimalsRequest()
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).filter { $0.labels.contains { $0.identifier == "Dog" } }.map(\.boundingBox)
}

/// How much two boxes overlap: 0 when apart, 1 when the same.
func overlap(_ first: CGRect, _ second: CGRect) -> Double {
    let shared = first.intersection(second)
    guard !shared.isNull else { return 0 }
    let sharedArea = shared.width * shared.height
    return sharedArea / (first.width * first.height + second.width * second.height - sharedArea)
}

/// Follows Cosmo through a clip when other dogs are in view: each frame, the dog whose box
/// overlaps where Cosmo just was. With no recent sighting it takes the dog nearest the middle of
/// the picture, since Edward keeps Cosmo in the middle when filming him. If Cosmo vanishes while
/// other dogs stay, it skips frames rather than risk teaching the model another dog's position.
struct CosmoFollower {
    /// How long a sighting counts as "where Cosmo just was".
    static let secondsRemembered = 1.0
    private var last: (box: CGRect, time: Double)?

    enum Result { case cosmo(CGRect), noDog, unsure }

    mutating func find(in boxes: [CGRect], at time: Double) -> Result {
        guard !boxes.isEmpty else { return .noDog }
        let recent = last.flatMap { time - $0.time <= Self.secondsRemembered ? $0.box : nil }
        let chosen: CGRect?
        if let recent {
            let best = boxes.max { overlap($0, recent) < overlap($1, recent) }
            chosen = best.flatMap { overlap($0, recent) >= 0.2 ? $0 : nil }
        } else {
            func distanceFromMiddle(_ box: CGRect) -> Double { hypot(box.midX - 0.5, box.midY - 0.5) }
            chosen = boxes.min { distanceFromMiddle($0) < distanceFromMiddle($1) }
        }
        guard let chosen else { return .unsure }
        last = (chosen, time)
        return .cosmo(chosen)
    }
}

/// A box from Vision (0...1, origin bottom left) in the picture's pixels (origin top left),
/// grown a little so paws and tail aren't cut off.
func pixelBox(_ box: CGRect, in image: CGImage) -> CGRect {
    let width = Double(image.width), height = Double(image.height)
    var pixels = CGRect(
        x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
    pixels = pixels.insetBy(dx: -pixels.width * 0.15, dy: -pixels.height * 0.15)
    return pixels.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
}

func saveJPEG(_ image: CGImage, to file: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

/// Saves a cut-out of the dog for every labeled frame of the clips under `folder`, one
/// subfolder per position. Returns the frames saved, how many had no dog found, and how many
/// were skipped because it wasn't clear which dog was Cosmo.
func cropFrames(of clips: [LabeledClip], into folder: URL) async throws
    -> (frames: [CroppedFrame], noDog: Int, unsure: Int)
{
    try? FileManager.default.removeItem(at: folder)
    for position in positions {
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent(position), withIntermediateDirectories: true)
    }
    var frames: [CroppedFrame] = []
    var noDog = 0
    var unsure = 0
    for clip in clips {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.video))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var follower = CosmoFollower()
        for range in clip.ranges {
            for time in stride(from: range.from, through: range.to, by: secondsBetweenFrames) {
                let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
                let box: CGRect
                switch follower.find(in: try dogBoxes(in: image), at: time) {
                case .cosmo(let found): box = found
                case .noDog: noDog += 1; continue
                case .unsure: unsure += 1; continue
                }
                guard let dog = image.cropping(to: pixelBox(box, in: image)) else {
                    noDog += 1
                    continue
                }
                let file = folder.appendingPathComponent(range.position)
                    .appendingPathComponent(String(format: "%@_%06.2f.jpg", clip.name, time))
                try saveJPEG(dog, to: file)
                frames.append(CroppedFrame(clip: clip.name, time: time, position: range.position, file: file))
            }
        }
    }
    return (frames, noDog, unsure)
}

/// Cuts the dog out of every photo in `folder` (one subfolder per position), the same way as
/// Cosmo's frames, taking the biggest dog when there are several. The cut-outs are kept in a
/// "-crops" folder beside `folder` and reused on later runs, since there are thousands.
func cropPhotos(in folder: URL) throws -> (frames: [CroppedFrame], noDog: Int) {
    let cropsFolder = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + "-crops")
    let fileManager = FileManager.default
    var frames: [CroppedFrame] = []
    var noDog = 0
    for position in positions {
        let photos = (try? fileManager.contentsOfDirectory(
            at: folder.appendingPathComponent(position), includingPropertiesForKeys: nil)) ?? []
        let positionCrops = cropsFolder.appendingPathComponent(position)
        try fileManager.createDirectory(at: positionCrops, withIntermediateDirectories: true)
        for photo in photos where photo.pathExtension.lowercased() == "jpg" {
            let crop = positionCrops.appendingPathComponent(photo.lastPathComponent)
            if !fileManager.fileExists(atPath: crop.path) {
                guard let source = CGImageSourceCreateWithURL(photo as CFURL, nil),
                    let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                    let box = try dogBoxes(in: image).max(by: { $0.width * $0.height < $1.width * $1.height }),
                    let dog = image.cropping(to: pixelBox(box, in: image))
                else {
                    noDog += 1
                    continue
                }
                try saveJPEG(dog, to: crop)
            }
            frames.append(CroppedFrame(clip: "photo", time: 0, position: position, file: crop))
        }
    }
    return (frames, noDog)
}

func describe(_ frames: [CroppedFrame]) -> String {
    positions.map { position in "\(frames.count { $0.position == position }) \(position)" }.joined(separator: ", ")
}

print("1. CUTTING COSMO OUT OF EACH LABELED FRAME (one every \(secondsBetweenFrames) s)")
let training = try await cropFrames(of: trainClips, into: outputFolder.appendingPathComponent("train"))
print("   Training: \(training.frames.count) pictures (\(describe(training.frames))); "
    + "no dog found in \(training.noDog); not sure which dog was Cosmo in \(training.unsure)")
let testing = try await cropFrames(of: testClips, into: outputFolder.appendingPathComponent("test"))
print("   Testing:  \(testing.frames.count) pictures (\(describe(testing.frames))); "
    + "no dog found in \(testing.noDog); not sure which dog was Cosmo in \(testing.unsure)")

// Trains on exactly the pictures saved in this run, not whatever is in the folders: the
// Desktop's iCloud sync can put back pictures from an earlier run (as "name 3.jpg") after the
// folder is deleted, and those carried old labels into training.
var trainingFrames = training.frames
if let otherDogPhotos {
    let photos = try cropPhotos(in: otherDogPhotos)
    print("   Other dogs: \(photos.frames.count) photos (\(describe(photos.frames))); no dog found in \(photos.noDog)")
    trainingFrames += photos.frames
}
let trainingPictures = Dictionary(grouping: trainingFrames, by: \.position).mapValues { $0.map(\.file) }
let trainedPositions = positions.filter { trainingPictures[$0] != nil }
guard trainedPositions.count >= 2 else {
    print("Training needs pictures of at least two positions.")
    exit(1)
}

/// Writes the score lines shared by both kinds of model. `guess` is nil when the model can't
/// tell at all (for the joints model: no skeleton found), which counts as wrong.
func report(_ frames: [CroppedFrame], guess: (CroppedFrame) throws -> String?) rethrows {
    var right = 0
    var cantTell = 0
    var mixUps: [String: Int] = [:]
    var rightByPosition: [String: Int] = [:]
    for frame in frames {
        guard let guessed = try guess(frame) else {
            cantTell += 1
            continue
        }
        if guessed == frame.position {
            right += 1
            rightByPosition[frame.position, default: 0] += 1
        } else {
            mixUps["\(frame.position) read as \(guessed)", default: 0] += 1
        }
    }
    for position in positions {
        let count = frames.count { $0.position == position }
        if count > 0 { print("   \(position): \(rightByPosition[position, default: 0]) of \(count) right") }
    }
    for (mixUp, count) in mixUps.sorted(by: { $0.value > $1.value }) { print("   \(count) × \(mixUp)") }
    if cantTell > 0 {
        let told = frames.count - cantTell
        print(String(format: "   No skeleton found in %d (counted as wrong). Of the %d with a skeleton: %d right (%.1f in 10).",
            cantTell, told, right, told == 0 ? 0 : Double(right) / Double(told) * 10))
    }
    let share = frames.isEmpty ? 0 : Double(right) / Double(frames.count)
    print(String(format: "\nRESULT: %d of %d test frames right (%.1f in 10). Edward's target: 8 to 9 in 10.",
        right, frames.count, share * 10))
}

// MARK: - Joints model (--joints): reads the position from the skeleton, not the picture

/// The 25 joints Vision finds, in a fixed order, and each one's mirror image (left <-> right).
let jointNames: [VNAnimalBodyPoseObservation.JointName] = [
    .leftEarTop, .leftEarMiddle, .leftEarBottom, .rightEarTop, .rightEarMiddle, .rightEarBottom,
    .leftEye, .rightEye, .nose, .neck,
    .leftFrontElbow, .leftFrontKnee, .leftFrontPaw, .rightFrontElbow, .rightFrontKnee, .rightFrontPaw,
    .leftBackElbow, .leftBackKnee, .leftBackPaw, .rightBackElbow, .rightBackKnee, .rightBackPaw,
    .tailTop, .tailMiddle, .tailBottom,
]
let mirroredJoint = [3, 4, 5, 0, 1, 2, 7, 6, 8, 9, 13, 14, 15, 10, 11, 12, 19, 20, 21, 16, 17, 18, 22, 23, 24]
/// The app's own cut-off for trusting a joint (DogPoseDetector.minimumConfidence).
let minimumJointConfidence: Float = 0.3
/// Fewer joints than this is too little of a skeleton to judge a position from.
let minimumJoints = 5

/// The skeleton in a picture as one number per joint coordinate: each joint's place relative to
/// the middle of the skeleton, in units of the skeleton's size (so where the dog is in the
/// picture and how big doesn't matter), y up. Missing joints are 0 with "found" 0.
func jointFeatures(of picture: URL) throws -> [Double]? {
    guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    let request = VNDetectAnimalBodyPoseRequest()
    try VNImageRequestHandler(cgImage: image).perform([request])
    let width = Double(image.width), height = Double(image.height)
    let skeletons: [[CGPoint?]] = (request.results ?? []).map { observation in
        let points = (try? observation.recognizedPoints(.all)) ?? [:]
        return jointNames.map { name in
            guard let point = points[name], point.confidence >= minimumJointConfidence else { return nil }
            return CGPoint(x: point.location.x * width, y: point.location.y * height)
        }
    }
    guard let joints = skeletons.max(by: { $0.count { $0 != nil } < $1.count { $0 != nil } }),
        joints.count(where: { $0 != nil }) >= minimumJoints
    else { return nil }
    let found = joints.compactMap { $0 }
    let minX = found.map(\.x).min()!, maxX = found.map(\.x).max()!
    let minY = found.map(\.y).min()!, maxY = found.map(\.y).max()!
    let middle = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
    let size = max(maxX - minX, maxY - minY, 1)
    return joints.flatMap { joint -> [Double] in
        guard let joint else { return [0, 0, 0] }
        return [(joint.x - middle.x) / size, (joint.y - middle.y) / size, 1]
    }
}

/// The same skeleton seen in a mirror: x flipped and left and right joints swapped.
func mirrored(_ features: [Double]) -> [Double] {
    mirroredJoint.flatMap { source in
        [-features[source * 3], features[source * 3 + 1], features[source * 3 + 2]]
    }
}

let featureColumns = jointNames.indices.flatMap { ["j\($0)x", "j\($0)y", "j\($0)found"] }

func jointTable(_ rows: [[Double]], labels: [String]?) -> DataFrame {
    var table = DataFrame()
    for (index, name) in featureColumns.enumerated() { table.append(column: Column(name: name, contents: rows.map { $0[index] })) }
    if let labels { table.append(column: Column(name: "position", contents: labels)) }
    return table
}

if CommandLine.arguments.contains("--joints") {
    print("\n2. FINDING THE SKELETON in each training picture, and TRAINING on the joints")
    var rows: [[Double]] = []
    var labels: [String] = []
    var noSkeleton = 0
    for frame in trainingFrames {
        guard let features = try jointFeatures(of: frame.file) else {
            noSkeleton += 1
            continue
        }
        rows += [features, mirrored(features)]
        labels += [frame.position, frame.position]
    }
    print("   Skeletons: \(rows.count / 2) of \(trainingFrames.count) training pictures (no skeleton in \(noSkeleton)); "
        + "each also mirrored")
    let classifier = try MLBoostedTreeClassifier(
        trainingData: jointTable(rows, labels: labels), targetColumn: "position", featureColumns: featureColumns,
        parameters: MLBoostedTreeClassifier.ModelParameters(validation: .none, maxDepth: 6, maxIterations: 200))
    print(String(format: "   Right on its own training skeletons: %.0f%% (not a fair test; see below)",
        (1 - classifier.trainingMetrics.classificationError) * 100))
    let modelFile = outputFolder.appendingPathComponent("CosmoPostureJoints.mlmodel")
    try classifier.write(to: modelFile)
    print("   Saved \(modelFile.path)")

    print("\n3. TESTING on \(testClips.map(\.name).joined(separator: ", ")) (never seen in training)")
    var guesses: [URL: String] = [:]
    let testWithSkeleton = try testing.frames.compactMap { frame in try jointFeatures(of: frame.file).map { (frame, $0) } }
    if !testWithSkeleton.isEmpty {
        let predicted = try classifier.predictions(from: jointTable(testWithSkeleton.map(\.1), labels: nil))
        for (index, pair) in testWithSkeleton.enumerated() { guesses[pair.0.file] = predicted[index] as? String }
    }
    report(testing.frames) { guesses[$0.file] }
    exit(0)
}

// MARK: - Training

print("\n2. TRAINING on \(trainClips.map(\.name).joined(separator: ", "))")
// Mirrored and slightly zoomed copies stand in for some of the angles the clips don't show.
let parameters = MLImageClassifier.ModelParameters(augmentation: [.flip, .crop])
let classifier = try MLImageClassifier(trainingData: .filesByLabel(trainingPictures), parameters: parameters)
let trainingAccuracy = 1 - classifier.trainingMetrics.classificationError
print(String(format: "   Right on its own training pictures: %.0f%% (not a fair test; see below)", trainingAccuracy * 100))
let modelFile = outputFolder.appendingPathComponent("CosmoPosture.mlmodel")
try classifier.write(to: modelFile)
print("   Saved \(modelFile.path)")

// MARK: - Testing on clips it never saw

print("\n3. TESTING on \(testClips.map(\.name).joined(separator: ", ")) (never seen in training)")
if positions.contains(where: { position in
    !trainedPositions.contains(position) && testing.frames.contains { $0.position == position }
}) {
    print("   Note: the test has positions the model never trained on, so it can't get those right.")
}
try report(testing.frames) { try classifier.prediction(from: $0.file) }
