// PostureCheck: runs the app's analysis on a clip and prints the posture measurements of the
// main dog every half second, to tune and check sit / lie-down detection against known times.
//
// Build: swiftc -O Tools/PostureCheck/main.swift pupjournal/pupjournal/{DogPose,DogPoseDetector,CoatColor,ClipAnalyzer,DogPosture}.swift -o build/PostureCheck
// Run:   ./build/PostureCheck TestClips/side/IMG_2003.MOV [start-seconds end-seconds]

import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard let clipPath = arguments.first else {
    print("Usage: PostureCheck <clip> [start end]")
    exit(1)
}
let start = arguments.count > 1 ? Double(arguments[1]) ?? 0 : 0
let end = arguments.count > 2 ? Double(arguments[2]) ?? .infinity : .infinity

let analysis = try await ClipAnalyzer.analyze(URL(fileURLWithPath: clipPath)) { _ in }
let aspect = analysis.videoSize.height / max(analysis.videoSize.width, 1)
print("time    tilt°  rear   front  reach  steady posture")
var smoother = PostureSmoother()
for frame in analysis.frames {
    let mainDog = frame.dogs.max(by: { $0.joints.count < $1.joints.count })
    let steady = smoother.add(mainDog.flatMap { PostureReader.posture(of: $0, aspectRatio: aspect) })
    guard frame.time >= start && frame.time <= end, frame.time.truncatingRemainder(dividingBy: 0.5) < 0.05 else { continue }
    let time = String(format: "%d:%04.1f", Int(frame.time) / 60, frame.time.truncatingRemainder(dividingBy: 60))
    // The dog with the most joints found is the main one.
    guard let dog = frame.dogs.max(by: { $0.joints.count < $1.joints.count }),
        let measured = PostureReader.measurements(of: dog, aspectRatio: aspect)
    else {
        let best = frame.dogs.max(by: { $0.joints.count < $1.joints.count })
        let groups: [(String, [DogJoint])] = [
            ("neck", [.neck]), ("tail", [.tailTop]), ("frontLeg", [.leftFrontPaw, .rightFrontPaw, .leftFrontKnee, .rightFrontKnee]),
            ("backLeg", [.leftBackPaw, .rightBackPaw, .leftBackKnee, .rightBackKnee]), ("face", [.nose, .leftEye, .rightEye]),
        ]
        let missing = groups.filter { group in !group.1.contains { best?.joints[$0] != nil } }.map(\.0)
        print("\(time)  - \(best == nil ? "no dog" : "missing " + missing.joined(separator: ","))  [\(steady?.label ?? "?")]")
        continue
    }
    print(
        String(format: "%@  %5.0f  %5.2f  %5.2f  %5.2f  ", time, measured.backTilt, measured.rearHeight, measured.frontHeight, measured.frontReach)
            + (steady?.label ?? "?"))
}
