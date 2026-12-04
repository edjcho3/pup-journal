// EnergyCheck: measures how much Cosmo is moving in each second of a clip, from his skeleton,
// as a first step toward reading his energy (roadmap: excitement and stress in sessions).
//
// Movement is measured as in the app (DogMovement in DogEnergy.swift): how much the skeleton
// changes shape from one analyzed frame to the next, in skeleton sizes per second, averaged
// over each second. The app's energy levels (EnergyLevel) were set from this tool's readings.
//
// Build: swiftc -O Tools/EnergyCheck/main.swift pupjournal/pupjournal/{DogPose,DogPoseDetector,CoatColor,ClipAnalyzer,DogPosture,DogEnergy}.swift -o build/EnergyCheck
// Run:   ./build/EnergyCheck TestClips/training/IMG_2307.MOV [more clips] > energy.json
// Prints JSON: for each clip, each second's movement (null when the skeleton was found too
// rarely in that second to tell) and how many of that second's frames had a skeleton.

import CoreGraphics
import Foundation

/// A second needs this many measured frame-to-frame changes to give a reading.
let minimumChangesPerSecond = 3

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
    let skeletons = analysis.mainDogs.map { $0.flatMap { DogMovement.joints(of: $0, videoSize: analysis.videoSize) } }
    // Change per frame, scaled to per second; nil when either frame had no usable skeleton.
    var changes: [Double?] = [nil]
    for index in skeletons.indices.dropFirst() {
        guard let earlier = skeletons[index - 1], let later = skeletons[index] else {
            changes.append(nil)
            continue
        }
        changes.append(DogMovement.change(from: earlier, to: later).map { $0 * analysis.framesPerSecond })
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
