// PoseCheck: runs Apple Vision's animal body pose detection on test clips and
// reports how reliably it finds a dog's tail, ears, head and legs. It also saves
// a few frames with the detected points drawn on, to check them by eye.
//
// Usage: PoseCheck <output-folder> <clip> [<clip> ...]

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

typealias Joint = VNAnimalBodyPoseObservation.JointName

let samplesPerSecond = 4.0
let annotatedFramesPerClip = 6
let minimumConfidence: Float = 0.3

/// Body parts we care about for body language, and the joints that make them up.
let bodyParts: [(name: String, joints: [Joint], color: CGColor)] = [
    ("Tail", [.tailTop, .tailMiddle, .tailBottom], CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1)),
    (
        "Ears",
        [.leftEarTop, .leftEarMiddle, .leftEarBottom, .rightEarTop, .rightEarMiddle, .rightEarBottom],
        CGColor(red: 1, green: 0.8, blue: 0, alpha: 1)
    ),
    ("Eyes/nose", [.leftEye, .rightEye, .nose], CGColor(red: 0.2, green: 0.9, blue: 1, alpha: 1)),
    (
        "Front legs",
        [.leftFrontElbow, .leftFrontKnee, .leftFrontPaw, .rightFrontElbow, .rightFrontKnee, .rightFrontPaw],
        CGColor(red: 0.3, green: 1, blue: 0.3, alpha: 1)
    ),
    (
        "Back legs",
        [.leftBackElbow, .leftBackKnee, .leftBackPaw, .rightBackElbow, .rightBackKnee, .rightBackPaw],
        CGColor(red: 0.8, green: 0.4, blue: 1, alpha: 1)
    ),
]

/// Lines drawn between joints so the skeleton is easy to read.
let skeletonLines: [(Joint, Joint)] = [
    (.nose, .neck), (.neck, .tailTop), (.tailTop, .tailMiddle), (.tailMiddle, .tailBottom),
    (.leftEarBottom, .leftEarMiddle), (.leftEarMiddle, .leftEarTop),
    (.rightEarBottom, .rightEarMiddle), (.rightEarMiddle, .rightEarTop),
    (.neck, .leftFrontElbow), (.leftFrontElbow, .leftFrontKnee), (.leftFrontKnee, .leftFrontPaw),
    (.neck, .rightFrontElbow), (.rightFrontElbow, .rightFrontKnee), (.rightFrontKnee, .rightFrontPaw),
    (.tailTop, .leftBackElbow), (.leftBackElbow, .leftBackKnee), (.leftBackKnee, .leftBackPaw),
    (.tailTop, .rightBackElbow), (.rightBackElbow, .rightBackKnee), (.rightBackKnee, .rightBackPaw),
]

struct ClipReport {
    var framesSampled = 0
    var framesWithDog = 0
    var framesWithSeveralAnimals = 0
    var framesWithPart: [String: Int] = [:]
}

func confidentPoints(_ observation: VNAnimalBodyPoseObservation) -> [Joint: CGPoint] {
    guard let points = try? observation.recognizedPoints(.all) else { return [:] }
    return points.compactMapValues { $0.confidence >= minimumConfidence ? $0.location : nil }
}

func detectAnimals(in image: CGImage) throws -> [VNAnimalBodyPoseObservation] {
    let request = VNDetectAnimalBodyPoseRequest()
    try VNImageRequestHandler(cgImage: image).perform([request])
    return request.results ?? []
}

/// Draws every detected animal's confident joints over the frame.
func annotate(_ image: CGImage, with animals: [VNAnimalBodyPoseObservation]) -> CGImage? {
    let width = image.width, height = image.height
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    // Vision and Core Graphics both put (0, 0) at the bottom left, so normalized
    // points only need scaling.
    func toPixels(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * CGFloat(width), y: point.y * CGFloat(height))
    }
    let scale = CGFloat(width) / 1080
    for animal in animals {
        let points = confidentPoints(animal)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.8))
        context.setLineWidth(4 * scale)
        for (from, to) in skeletonLines {
            guard let start = points[from], let end = points[to] else { continue }
            context.strokeLineSegments(between: [toPixels(start), toPixels(end)])
        }
        for part in bodyParts {
            context.setFillColor(part.color)
            for joint in part.joints {
                guard let point = points[joint] else { continue }
                let center = toPixels(point), radius = 12 * scale
                context.fillEllipse(
                    in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
    }
    return context.makeImage()
}

func savePNG(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

func checkClip(_ clipURL: URL, outputFolder: URL) async throws -> ClipReport {
    let asset = AVURLAsset(url: clipURL)
    let duration = try await asset.load(.duration).seconds
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true  // iPhone video is stored sideways
    generator.maximumSize = CGSize(width: 1080, height: 1080)
    let tolerance = CMTime(seconds: 0.05, preferredTimescale: 600)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance

    let sampleCount = Int(duration * samplesPerSecond)
    let annotateEvery = max(1, sampleCount / annotatedFramesPerClip)
    let clipName = clipURL.deletingPathExtension().lastPathComponent
    var report = ClipReport()

    for index in 0..<sampleCount {
        let time = CMTime(seconds: Double(index) / samplesPerSecond, preferredTimescale: 600)
        let (image, _) = try await generator.image(at: time)
        let animals = try detectAnimals(in: image)
        report.framesSampled += 1
        if !animals.isEmpty { report.framesWithDog += 1 }
        if animals.count > 1 { report.framesWithSeveralAnimals += 1 }
        let found = animals.reduce(into: Set<Joint>()) { $0.formUnion(confidentPoints($1).keys) }
        for part in bodyParts where part.joints.contains(where: found.contains) {
            report.framesWithPart[part.name, default: 0] += 1
        }
        if index % annotateEvery == 0, let annotated = annotate(image, with: animals) {
            let seconds = String(format: "%05.2f", time.seconds)
            savePNG(annotated, to: outputFolder.appendingPathComponent("\(clipName)_\(seconds)s.png"))
        }
    }
    return report
}

func percent(_ count: Int, of total: Int) -> String {
    total == 0 ? "-" : String(format: "%3.0f%%", Double(count) / Double(total) * 100)
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count >= 2 else {
    print("Usage: PoseCheck <output-folder> <clip> [<clip> ...]")
    exit(1)
}
let outputFolder = URL(fileURLWithPath: arguments.first!)
try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)

let header = ["Clip", "Frames", "Dog found", "2+ animals"] + bodyParts.map(\.name)
print(header.map { $0.padding(toLength: 11, withPad: " ", startingAt: 0) }.joined())
for path in arguments.dropFirst() {
    let clipURL = URL(fileURLWithPath: path)
    do {
        let report = try await checkClip(clipURL, outputFolder: outputFolder)
        let total = report.framesSampled
        let row =
            [clipURL.deletingPathExtension().lastPathComponent, "\(total)",
             percent(report.framesWithDog, of: total), percent(report.framesWithSeveralAnimals, of: total)]
            + bodyParts.map { percent(report.framesWithPart[$0.name, default: 0], of: total) }
        print(row.map { $0.padding(toLength: 11, withPad: " ", startingAt: 0) }.joined())
    } catch {
        print("\(clipURL.lastPathComponent): could not read clip (\(error.localizedDescription))")
    }
}
print("\nPercentages are the share of sampled frames where that part was found with confidence >= \(minimumConfidence).")
print("Annotated frames saved to \(outputFolder.path)")
