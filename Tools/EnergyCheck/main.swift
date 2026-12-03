// EnergyCheck: measures how much Cosmo is moving in each second of a clip, from his skeleton,
// as a first step toward reading his energy (roadmap: excitement and stress in sessions).
//
// Movement is how much the skeleton changes shape from one analyzed frame to the next: every
// joint is taken relative to the middle of the skeleton and divided by its size, so the camera
// panning or zooming, or Cosmo being near or far, doesn't count, only his legs, head and tail
// moving. It is in skeleton-sizes per second, averaged over each second.
//
// The middle and size come only from the joints found in both frames. Vision often misses a
// few joints for a frame; measuring with them made the middle jump, which read as movement
// while Cosmo stood still (IMG_2307 at 0:12 and 0:15, Edward's check on 2026-12-03).
//
// Build: swiftc -O Tools/EnergyCheck/main.swift pupjournal/pupjournal/{DogPose,DogPoseDetector,CoatColor,ClipAnalyzer,DogPosture}.swift -o build/EnergyCheck
// Run:   ./build/EnergyCheck TestClips/training/IMG_2307.MOV [more clips] > energy.json
// Prints JSON: for each clip, each second's movement (null when the skeleton was found too
// rarely in that second to tell) and how many of that second's frames had a skeleton.

import CoreGraphics
import Foundation

/// Fewer joints than this is too little of a skeleton to measure.
let minimumJoints = 5
/// A second needs this many measured frame-to-frame changes to give a reading.
let minimumChangesPerSecond = 3

/// The joints found, in the video's pixels so a tall portrait picture doesn't stretch them.
func joints(of pose: DogPose, videoSize: CGSize) -> [DogJoint: CGPoint]? {
    guard pose.joints.count >= minimumJoints else { return nil }
    return pose.joints.mapValues { CGPoint(x: $0.x * videoSize.width, y: $0.y * videoSize.height) }
}

/// Each joint's place relative to the middle of these joints, in units of their size.
func shape(of points: [DogJoint: CGPoint]) -> [DogJoint: CGPoint] {
    let xs = points.values.map(\.x), ys = points.values.map(\.y)
    let middle = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
    let size = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!, 1)
    return points.mapValues { CGPoint(x: ($0.x - middle.x) / size, y: ($0.y - middle.y) / size) }
}

/// How far the joints found in both frames moved, on average, measuring the shape from those
/// joints only.
func change(from earlier: [DogJoint: CGPoint], to later: [DogJoint: CGPoint]) -> Double? {
    let shared = Set(earlier.keys).intersection(later.keys)
    guard shared.count >= minimumJoints - 1 else { return nil }
    let before = shape(of: earlier.filter { shared.contains($0.key) })
    let after = shape(of: later.filter { shared.contains($0.key) })
    let total = shared.reduce(0.0) { sum, joint in
        sum + hypot(after[joint]!.x - before[joint]!.x, after[joint]!.y - before[joint]!.y)
    }
    return total / Double(shared.count)
}

struct Second: Encodable {
    let start: Int
    let movement: Double?
    let framesWithSkeleton: Int
    let frames: Int
}

struct ClipEnergy: Encodable {
    let name: String
    let seconds: [Second]
}

var clips: [ClipEnergy] = []
for path in CommandLine.arguments.dropFirst() {
    let analysis = try await ClipAnalyzer.analyze(URL(fileURLWithPath: path)) { _ in }
    let skeletons = analysis.mainDogs.map { $0.flatMap { joints(of: $0, videoSize: analysis.videoSize) } }
    // Change per frame, scaled to per second; nil when either frame had no usable skeleton.
    var changes: [Double?] = [nil]
    for index in skeletons.indices.dropFirst() {
        guard let earlier = skeletons[index - 1], let later = skeletons[index] else {
            changes.append(nil)
            continue
        }
        changes.append(change(from: earlier, to: later).map { $0 * analysis.framesPerSecond })
    }
    let lastSecond = Int(analysis.frames.last?.time ?? 0)
    let seconds = (0...lastSecond).map { start in
        let inSecond = analysis.frames.indices.filter { Int(analysis.frames[$0].time) == start }
        let measured = inSecond.compactMap { changes[$0] }
        return Second(
            start: start,
            movement: measured.count >= minimumChangesPerSecond ? measured.reduce(0, +) / Double(measured.count) : nil,
            framesWithSkeleton: inSecond.count { skeletons[$0] != nil }, frames: inSecond.count)
    }
    clips.append(ClipEnergy(name: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, seconds: seconds))
    FileHandle.standardError.write(Data("Measured \(path)\n".utf8))
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(decoding: try encoder.encode(clips), as: UTF8.self))
