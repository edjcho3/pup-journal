// VoiceCheck: transcribes the speech in a clip with Apple's on-device speech recognition and
// runs the app's CommandMatcher over it, printing when each command is heard.
//
// Build (the Info.plist gives the tool permission text for speech recognition):
//   swiftc -O Tools/VoiceCheck/main.swift pupjournal/pupjournal/CommandMatcher.swift -o build/VoiceCheck \
//     -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Tools/VoiceCheck/Info.plist
// Run: ./build/VoiceCheck [--server] TestClips/IMG_1813.mov

import Foundation
import Speech

// Pass --server to compare with Apple's server recognition (sends the audio to Apple).
let useServer = CommandLine.arguments.contains("--server")
let clipPaths = CommandLine.arguments.dropFirst().filter { $0 != "--server" }
guard clipPaths.count == 1, let clipPath = clipPaths.first else {
    print("Usage: VoiceCheck [--server] <clip>")
    exit(1)
}

// Cosmo's commands and the words Edward uses for them.
let starterCommands = [
    SpokenCommand(name: "Sit", words: ["sit"]),
    SpokenCommand(name: "Down", words: ["down", "lay", "lie down", "lay down"]),
    SpokenCommand(name: "Shake", words: ["shake", "paw"]),
    SpokenCommand(name: "Come", words: ["come", "come here", "here"]),
    SpokenCommand(name: "Crate", words: ["crate"]),
]

let status = await withCheckedContinuation { continuation in
    SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
}
guard status == .authorized else {
    print("Speech recognition isn't allowed (status \(status.rawValue)). Allow it in System Settings → Privacy & Security → Speech Recognition.")
    exit(1)
}
guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
    print("Speech recognition isn't available on this Mac.")
    exit(1)
}

let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: clipPath))
request.requiresOnDeviceRecognition = !useServer && recognizer.supportsOnDeviceRecognition
request.contextualStrings = starterCommands.flatMap(\.words) + ["Cosmo"]
request.shouldReportPartialResults = false

let result: SFSpeechRecognitionResult = try await withCheckedThrowingContinuation { continuation in
    var finished = false
    recognizer.recognitionTask(with: request) { result, error in
        guard !finished else { return }
        if let error {
            finished = true
            continuation.resume(throwing: error)
        } else if let result, result.isFinal {
            finished = true
            continuation.resume(returning: result)
        }
    }
}

print("On-device: \(request.requiresOnDeviceRecognition)")
for (rank, alternative) in result.transcriptions.enumerated() {
    let timed = alternative.segments.map { String(format: "%@@%.1f", $0.substring, $0.timestamp) }
    print("Guess \(rank + 1): \(timed.joined(separator: " "))")
}
print("Transcript: \(result.bestTranscription.formattedString)\n")
var matcher = CommandMatcher(commands: starterCommands)
var heardSoFar = ""
for segment in result.bestTranscription.segments {
    heardSoFar += " " + segment.substring
    let time = String(format: "%5.2fs", segment.timestamp)
    if let command = matcher.newCommand(in: heardSoFar) {
        print("\(time)  \"\(segment.substring)\"  → heard \(command)")
    } else {
        print("\(time)  \"\(segment.substring)\"")
    }
}
