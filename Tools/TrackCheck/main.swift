// TrackCheck: runs the app's own analysis and dog tracker on a clip from the Mac, so
// "follow only my dog" can be checked on real footage without the iPhone.
//
// Usage: TrackCheck <output-folder> <clip> [<seconds> <x> <y>]
//   With no tap, prints every dog found in each frame with its position and coat color.
//   With a tap (normalized x and y, origin at the top left like the screen), follows the
//   dog nearest that point and saves frames showing the chosen dog in color, others in gray.
//
// Build together with the app's analysis files:
//   swiftc -O Tools/TrackCheck/main.swift pupjournal/pupjournal/{DogPose,DogPoseDetector,CoatColor,ClipAnalyzer,DogTracker}.swift -o build/TrackCheck

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2 || arguments.count == 5 else {
    print("Usage: TrackCheck <output-folder> <clip> [<seconds> <x> <y>]")
    exit(1)
}
let outputFolder = URL(fileURLWithPath: arguments[0])
let clipURL = URL(fileURLWithPath: arguments[1])
try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)

let analysis = try await ClipAnalyzer.analyze(clipURL) { _ in }

func describe(_ dog: DogPose) -> String {
    let center = dog.center.map { String(format: "(%.2f, %.2f)", $0.x, 1 - $0.y) } ?? "(?)"
    let coat = dog.coatColor.map { String(format: "rgb %.2f %.2f %.2f", $0.red, $0.green, $0.blue) } ?? "no coat"
    return "\(center) \(coat)"
}

guard arguments.count == 5, let seconds = Double(arguments[2]), let x = Double(arguments[3]),
    let y = Double(arguments[4])
else {
    for (index, frame) in analysis.frames.enumerated() {
        print(String(format: "%5.1fs", Double(index) / analysis.framesPerSecond), frame.dogs.map(describe))
    }
    exit(0)
}

let startIndex = Int((seconds * analysis.framesPerSecond).rounded())
let tap = CGPoint(x: x, y: 1 - y)
guard let dogIndex = DogTracker.dogIndex(nearestTo: tap, in: analysis.frames[startIndex]) else {
    print("No dog near that point at \(seconds)s. Dogs there:", analysis.frames[startIndex].dogs.map(describe))
    exit(1)
}
let tracked = DogTracker.follow(dogIndex, from: startIndex, in: analysis.frames)
print("Chose", describe(analysis.frames[startIndex].dogs[dogIndex]))

var found = 0, holding = 0, lost = 0
for (index, state) in tracked.enumerated() {
    let label: String
    switch state {
    case .found(let dog): found += 1; label = "found   " + describe(dog)
    case .holding: holding += 1; label = "holding"
    case .lost: lost += 1; label = "LOST"
    }
    print(String(format: "%5.1fs", Double(index) / analysis.framesPerSecond), label,
          "| \(analysis.frames[index].dogs.count) dog(s) in frame")
}
print("\nFound \(found), holding \(holding), lost \(lost) of \(tracked.count) frames")

// Save every fifth frame with the chosen dog drawn in color and other dogs in gray.
let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clipURL))
generator.appliesPreferredTrackTransform = true
generator.maximumSize = CGSize(width: 960, height: 960)
generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

func draw(_ dog: DogPose, color: CGColor, in context: CGContext, width: Int, height: Int) {
    func pixel(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * Double(width), y: point.y * Double(height)) }
    context.setStrokeColor(color)
    context.setFillColor(color)
    context.setLineWidth(3)
    for (from, to) in DogJoint.skeletonLines {
        guard let start = dog.joints[from], let end = dog.joints[to] else { continue }
        context.strokeLineSegments(between: [pixel(start), pixel(end)])
    }
    for point in dog.joints.values {
        let center = pixel(point)
        context.fillEllipse(in: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
    }
}

for index in stride(from: 0, to: tracked.count, by: 5) {
    let time = CMTime(seconds: analysis.frames[index].time, preferredTimescale: 600)
    let (image, _) = try await generator.image(at: time)
    let width = image.width, height = image.height
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { continue }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    for dog in analysis.frames[index].dogs {
        draw(dog, color: CGColor(gray: 0.6, alpha: 0.9), in: context, width: width, height: height)
    }
    let border: CGColor
    switch tracked[index] {
    case .found(let dog):
        draw(dog, color: CGColor(red: 0, green: 1, blue: 0.3, alpha: 1), in: context, width: width, height: height)
        border = CGColor(red: 0, green: 1, blue: 0.3, alpha: 1)
    case .holding(let dog):
        draw(dog, color: CGColor(red: 1, green: 0.6, blue: 0, alpha: 1), in: context, width: width, height: height)
        border = CGColor(red: 1, green: 0.6, blue: 0, alpha: 1)
    case .lost:
        border = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    }
    context.setStrokeColor(border)
    context.setLineWidth(16)
    context.stroke(CGRect(x: 0, y: 0, width: width, height: height))
    guard let annotated = context.makeImage(),
        let destination = CGImageDestinationCreateWithURL(
            outputFolder.appendingPathComponent(String(format: "frame_%05.1fs.png", analysis.frames[index].time))
                as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { continue }
    CGImageDestinationAddImage(destination, annotated, nil)
    CGImageDestinationFinalize(destination)
}
print("Annotated frames saved to \(outputFolder.path): green = following, orange = holding, red border = lost")
