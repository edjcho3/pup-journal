import AVFoundation
import Observation
import Speech

/// One update from speech recognition: every guess at what was said so far.
nonisolated struct RecognitionUpdate: Sendable {
    let guesses: [String]
    let isFinal: Bool
    let failed: Bool
}

/// Listens to the microphone and reports each training command the trainer says.
@Observable
final class CommandListener {
    enum State: Equatable {
        case off
        case starting
        case listening
        case denied
        case unavailable
        case failed(String)
    }

    private(set) var state: State = .off
    /// The recognizer's best guess at what was said most recently, shown so the trainer can
    /// see what the phone heard.
    private(set) var lastHeard = ""

    private let audioEngine = AVAudioEngine()
    private let audioSink = RecognitionAudioSink()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var matcher = CommandMatcher(commands: [])
    private var hints: [String] = []
    private var onCommand: (String) -> Void = { _ in }
    private var updates: AsyncStream<RecognitionUpdate>.Continuation?
    private var updatesTask: Task<Void, Never>?
    /// Failures in a row without hearing anything, to stop instead of retrying forever.
    private var failuresInARow = 0

    var isOn: Bool { state == .starting || state == .listening }

    /// Starts listening for `commands`. `extraHints` are other words the trainer often says,
    /// such as the dog's name, which help the recognizer pick the right words.
    func start(commands: [SpokenCommand], extraHints: [String], onCommand: @escaping (String) -> Void) async {
        guard !isOn else { return }
        state = .starting
        guard await Self.hasPermissions() else {
            state = .denied
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            state = .unavailable
            return
        }
        self.recognizer = recognizer
        self.matcher = CommandMatcher(commands: commands)
        self.hints = commands.flatMap(\.words) + extraHints
        self.onCommand = onCommand
        failuresInARow = 0
        lastHeard = ""
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = audioEngine.inputNode
            input.installTap(
                onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0), block: audioSink.tapBlock())
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            stop()
            state = .failed("The microphone couldn't start (\(error.localizedDescription)).")
            return
        }
        let (stream, continuation) = AsyncStream.makeStream(of: RecognitionUpdate.self)
        updates = continuation
        updatesTask = Task {
            for await update in stream { handle(update) }
        }
        beginRecognition()
        state = .listening
    }

    func stop() {
        task?.cancel()
        task = nil
        audioSink.replaceRequest(with: nil)
        updates?.finish()
        updates = nil
        updatesTask?.cancel()
        updatesTask = nil
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if isOn { state = .off }
    }

    /// Starts a new transcript. Apple limits each one to about a minute, so this runs again
    /// whenever the previous one ends while the app is still listening.
    private func beginRecognition() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.contextualStrings = hints
        audioSink.replaceRequest(with: request)
        matcher.reset()
        guard let updates else { return }
        task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler(sendingTo: updates))
    }

    /// The result callback, which speech recognition calls on a background thread. It only
    /// passes plain values on to the main thread through the stream.
    private nonisolated static func resultHandler(
        sendingTo updates: AsyncStream<RecognitionUpdate>.Continuation
    ) -> (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { result, error in
            updates.yield(
                RecognitionUpdate(
                    guesses: result?.transcriptions.map(\.formattedString) ?? [],
                    isFinal: result?.isFinal ?? false, failed: error != nil))
        }
    }

    private func handle(_ update: RecognitionUpdate) {
        guard state == .listening else { return }
        if let best = update.guesses.first, !best.isEmpty { lastHeard = best }
        if let command = matcher.newCommand(inAnyOf: update.guesses) {
            onCommand(command)
        }
        failuresInARow = update.failed && update.guesses.isEmpty ? failuresInARow + 1 : 0
        if failuresInARow >= 5 {
            stop()
            state = .failed("Speech recognition keeps stopping. Tap Listen to try again.")
        } else if update.isFinal || update.failed {
            beginRecognition()
        }
    }

    private static func hasPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}

/// Passes microphone audio to the current speech request. The microphone delivers audio on
/// its own thread, so the request is guarded by a lock.
nonisolated final class RecognitionAudioSink: @unchecked Sendable {
    // Unchecked: `request` is only read or written while holding `lock`.
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    /// Ends the old request's audio and sends future audio to `newRequest`.
    func replaceRequest(with newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock {
            request?.endAudio()
            request = newRequest
        }
    }

    /// The block the microphone calls with each piece of audio.
    func tapBlock() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            lock.withLock { request?.append(buffer) }
        }
    }
}
