// ClipCheck: checks the app's voice and posture detection on a clip against a timeline of what
// really happened, written by Edward (see Tools/ClipCheck/timelines/). Prints PASS or FAIL for
// each check and exits with an error if any fail.
//
// Timeline lines:  position <from-seconds> <to-seconds> <standing|sitting|lyingDown>
//                  said <Command> <from-seconds> <to-seconds>
//
// Build: swiftc -O Tools/ClipCheck/main.swift pupjournal/pupjournal/{DogPose,DogPoseDetector,CoatColor,ClipAnalyzer,DogPosture,CommandSpotter,TrainingSessionModel}.swift -o build/ClipCheck
// Run:   ./build/ClipCheck TestClips/side/IMG_2003.MOV Tools/ClipCheck/timelines/IMG_2003.txt

import AVFoundation
import Foundation
import Speech

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2 else {
    print("Usage: ClipCheck <clip> <timeline>")
    exit(1)
}
let clipPath = arguments[0]

// MARK: - What really happened (Edward's timeline)

var positionTruth: [(from: Double, to: Double, posture: DogPosture)] = []
var spokenTruth: [(command: String, from: Double, to: Double)] = []
for line in try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n") {
    let parts = line.split(separator: " ").map(String.init)
    guard let kind = parts.first, !kind.hasPrefix("#") else { continue }
    if kind == "position", parts.count == 4, let from = Double(parts[1]), let to = Double(parts[2]),
        let posture = DogPosture(rawValue: parts[3])
    {
        positionTruth.append((from, to, posture))
    } else if kind == "said", parts.count == 4, let from = Double(parts[2]), let to = Double(parts[3]) {
        spokenTruth.append((parts[1], from, to))
    } else {
        print("Can't read timeline line: \(line)")
        exit(1)
    }
}

let commands = [
    SpokenCommand(name: "Sit", words: ["sit"]),
    SpokenCommand(name: "Down", words: ["down", "lay", "lie down", "lay down"]),
    SpokenCommand(name: "Stay", words: ["stay"]),
    SpokenCommand(name: "Shake", words: ["shake", "paw"]),
    SpokenCommand(name: "Come", words: ["come", "come here", "here"]),
    SpokenCommand(name: "Crate", words: ["crate"]),
    SpokenCommand(name: "Drop", words: ["drop", "drop it"]),
]
let secondsToDoCommand = 10.0  // the app waits this long after a command

// MARK: - Run the app's own detection on the clip

func clock(_ seconds: Double) -> String {
    String(format: "%d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
}

let analysis = try await ClipAnalyzer.analyze(URL(fileURLWithPath: clipPath)) { _ in }
let postures = analysis.steadyPostures(of: analysis.mainDogs)
func posture(at seconds: Double) -> DogPosture? {
    analysis.frameIndex(at: seconds).flatMap { $0 < postures.count ? postures[$0] : nil }
}

struct HeardCommand {
    let name: String
    let phraseStart: Double
    let fromQuickGuess: Bool
    let text: String
}

let audioURL = URL.temporaryDirectory.appending(path: "clipcheck-\(UUID().uuidString).m4a")
defer { try? FileManager.default.removeItem(at: audioURL) }
guard let export = AVAssetExportSession(asset: AVURLAsset(url: URL(fileURLWithPath: clipPath)), presetName: AVAssetExportPresetAppleM4A)
else { fatalError("Couldn't read the clip's sound.") }
try await export.export(to: audioURL, as: .m4a)
let transcriber = SpeechTranscriber(
    locale: Locale(identifier: "en-US"), transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
    attributeOptions: [.audioTimeRange])
if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
    try await download.downloadAndInstall()
}
let analyzer = SpeechAnalyzer(modules: [transcriber])
let heardTask = Task { () -> [HeardCommand] in
    var spotter = CommandSpotter(commands: commands)
    var heard: [HeardCommand] = []
    for try await result in transcriber.results {
        guard let start = result.text.runs.compactMap(\.audioTimeRange).first?.start.seconds else { continue }
        let text = String(result.text.characters).trimmingCharacters(in: .whitespaces)
        for name in spotter.newCommands(in: text, isFinal: result.isFinal) {
            heard.append(HeardCommand(name: name, phraseStart: start, fromQuickGuess: !result.isFinal, text: text))
        }
    }
    return heard
}
try await analyzer.start(inputAudioFile: AVAudioFile(forReading: audioURL), finishAfterFile: true)
let heard = try await heardTask.value

// MARK: - The checks

var failures = 0
func report(_ passed: Bool, _ message: String) {
    print("\(passed ? "PASS" : "FAIL")  \(message)")
    if !passed { failures += 1 }
}

print("1. POSTURE: does the position label match what Cosmo was doing?")
var matched = 0, total = 0
for segment in positionTruth {
    var segmentMatched = 0, segmentTotal = 0
    for frame in analysis.frames where frame.time >= segment.from && frame.time <= segment.to {
        segmentTotal += 1
        if posture(at: frame.time) == segment.posture { segmentMatched += 1 }
    }
    matched += segmentMatched
    total += segmentTotal
    report(
        segmentTotal > 0 && Double(segmentMatched) / Double(segmentTotal) >= 0.9,
        "\(clock(segment.from))–\(clock(segment.to)) should read \(segment.posture.label): \(segmentMatched) of \(segmentTotal) frames")
}
report(total > 0 && Double(matched) / Double(total) >= 0.95, "overall \(matched) of \(total) frames match (needs 95%)")

print("\n2. VOICE: did the app hear each command you said, and from a quick guess (while you were still talking)?")
var quick = 0, foundCount = 0
for spoken in spokenTruth {
    let match = heard.first { $0.name == spoken.command && $0.phraseStart >= spoken.from && $0.phraseStart <= spoken.to }
    if let match {
        foundCount += 1
        if match.fromQuickGuess { quick += 1 }
    }
    report(
        match != nil,
        "\(spoken.command) said between \(clock(spoken.from)) and \(clock(spoken.to)): "
            + (match.map { "heard at \(clock($0.phraseStart)) from a \($0.fromQuickGuess ? "quick guess" : "final result") (“\($0.text)”)" } ?? "NOT HEARD"))
}
report(foundCount == spokenTruth.count, "\(foundCount) of \(spokenTruth.count) spoken commands heard")
print("      (\(quick) of \(foundCount) were heard from quick guesses)")

print("\n3. DOG DOING THE COMMAND: after each Sit or Down the app heard, did the camera see Cosmo move into it and hold it for \(TrainingSessionModel.secondsToHold) s, within \(Int(secondsToDoCommand)) s?")
let targets: [String: DogPosture] = ["Sit": .sitting, "Down": .lyingDown]
for command in heard {
    guard let target = targets[command.name] else { continue }
    // If Cosmo was already in the position, the app says so and counts nothing (it must not
    // credit a position he was already in).
    if posture(at: command.phraseStart) == target {
        report(false, "\(command.name) heard at \(clock(command.phraseStart)): Cosmo was already \(target.inSentence), so nothing can count")
        continue
    }
    // The position must hold as long as the app needs, so a flicker while Cosmo moves doesn't count.
    let seen = analysis.frames.first { frame in
        frame.time > command.phraseStart && frame.time <= command.phraseStart + secondsToDoCommand
            && stride(from: 0.0, through: TrainingSessionModel.secondsToHold, by: 0.1).allSatisfy {
                posture(at: frame.time + $0) == target
            }
    }
    report(
        seen != nil,
        "\(command.name) heard at \(clock(command.phraseStart)): "
            + (seen.map { "\(target.label) seen at \(clock($0.time))" } ?? "\(target.label) NOT seen in the next \(Int(secondsToDoCommand)) s"))
}

print("\n4. REPLAY (information only): what would the camera have counted by itself on this clip?")
var replayTime = Date(timeIntervalSince1970: 0)
let replay = TrainingSessionModel(now: { replayTime })
let heardInOrder = heard.sorted { $0.phraseStart < $1.phraseStart }
var nextHeard = 0
var lastPosture: DogPosture?
for frame in analysis.frames {
    replayTime = Date(timeIntervalSince1970: frame.time)
    while nextHeard < heardInOrder.count, heardInOrder[nextHeard].phraseStart <= frame.time {
        let command = heardInOrder[nextHeard]
        nextHeard += 1
        replay.heard(command.name, expectedPosture: targets[command.name], currentPosture: posture(at: frame.time))
        let note = targets[command.name] != nil && posture(at: frame.time) == targets[command.name] ? "  (already in position, so it can't count)" : ""
        print("      \(clock(frame.time))  heard \(command.name)\(note)")
    }
    let current = posture(at: frame.time)
    if current != lastPosture {
        replay.dogPostureChanged(to: current)
        lastPosture = current
    }
    replay.expireAwaitedIfTimeIsUp()
    if let rep = replay.countIfHeld(currentPosture: current) {
        print("      \(clock(frame.time))  COUNTED \(rep.commandName) by the camera")
    }
}

print("\n\(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")")
exit(failures == 0 ? 0 : 1)
