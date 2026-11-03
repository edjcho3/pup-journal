// VoiceCheck: transcribes the speech in a clip with Apple's on-device speech model
// (SpeechAnalyzer, the same one the app uses) and runs the app's CommandSpotter over it,
// printing every command heard and when.
//
// Build: swiftc -O Tools/VoiceCheck/main.swift pupjournal/pupjournal/CommandSpotter.swift -o build/VoiceCheck
// Run:   ./build/VoiceCheck TestClips/side/IMG_2003.MOV [--all]   (--all also prints every phrase heard)

import AVFoundation
import Foundation
import Speech

let arguments = CommandLine.arguments.dropFirst()
let showEverything = arguments.contains("--all")
guard let clipPath = arguments.first(where: { $0 != "--all" }) else {
    print("Usage: VoiceCheck <clip> [--all]")
    exit(1)
}

// Cosmo's commands and the words Edward uses for them.
let commands = [
    SpokenCommand(name: "Sit", words: ["sit"]),
    SpokenCommand(name: "Down", words: ["down", "lay", "lie down", "lay down"]),
    SpokenCommand(name: "Stay", words: ["stay"]),
    SpokenCommand(name: "Shake", words: ["shake", "paw"]),
    SpokenCommand(name: "Come", words: ["come", "come here", "here"]),
    SpokenCommand(name: "Crate", words: ["crate"]),
    SpokenCommand(name: "Drop", words: ["drop", "drop it"]),
]

func timeText(_ seconds: Double) -> String {
    String(format: "%d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
}

// The speech model reads audio files, so take the clip's sound track out first.
let audioURL = URL.temporaryDirectory.appending(path: "voicecheck-\(UUID().uuidString).m4a")
defer { try? FileManager.default.removeItem(at: audioURL) }
guard let export = AVAssetExportSession(asset: AVURLAsset(url: URL(fileURLWithPath: clipPath)), presetName: AVAssetExportPresetAppleM4A)
else {
    print("Couldn't read the sound in \(clipPath).")
    exit(1)
}
try await export.export(to: audioURL, as: .m4a)

// The same settings as the app, so quick first guesses are checked too.
let transcriber = SpeechTranscriber(
    locale: Locale(identifier: "en-US"), transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
    attributeOptions: [.audioTimeRange])
if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
    print("Downloading the speech model…")
    try await download.downloadAndInstall()
}
let analyzer = SpeechAnalyzer(modules: [transcriber])
let printer = Task {
    var spotter = CommandSpotter(commands: commands)
    for try await result in transcriber.results {
        let phrase = String(result.text.characters).trimmingCharacters(in: .whitespaces)
        let phraseStart = result.text.runs.compactMap(\.audioTimeRange).first?.start.seconds ?? 0
        let heard = spotter.newCommands(in: phrase, phraseStart: phraseStart)
        let time = timeText(phraseStart)
        if !heard.isEmpty {
            print("\(time)  \(heard.joined(separator: ", ").padding(toLength: 14, withPad: " ", startingAt: 0))  “\(phrase)”")
        } else if showEverything {
            print("\(time)  \("".padding(toLength: 14, withPad: " ", startingAt: 0))  “\(phrase)”")
        }
    }
}
try await analyzer.start(inputAudioFile: AVAudioFile(forReading: audioURL), finishAfterFile: true)
try await printer.value
