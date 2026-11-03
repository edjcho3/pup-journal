import AVFoundation
import Observation
import Speech

/// Listens to the microphone and reports each training command the trainer says, using
/// Apple's on-device speech model (SpeechAnalyzer), which hears short commands far better
/// than the older recognizer did on Edward's training clips.
@Observable
final class CommandListener {
    enum State: Equatable {
        case off
        case starting
        case downloadingModel
        case listening
        case denied
        case unavailable
        case failed(String)
    }

    private(set) var state: State = .off
    /// What the phone heard most recently, shown so the trainer can see what it understood.
    private(set) var lastHeard = ""

    private let audioEngine = AVAudioEngine()
    private let audioSink = AnalyzerAudioSink()
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var spotter = CommandSpotter(commands: [])
    private var onCommand: (String) -> Void = { _ in }

    var isOn: Bool { [.starting, .downloadingModel, .listening].contains(state) }

    func start(commands: [SpokenCommand], onCommand: @escaping (String) -> Void) async {
        guard !isOn else { return }
        state = .starting
        lastHeard = ""
        spotter = CommandSpotter(commands: commands)
        self.onCommand = onCommand
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .denied
            return
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
            state = .unavailable
            return
        }
        let transcriber = SpeechTranscriber(
            // Quick first guesses (volatile, fast) let a command show up while it is being said.
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange])
        do {
            if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                state = .downloadingModel
                try await download.downloadAndInstall()
            }
            guard state != .off else { return }  // stopped while downloading
            guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                state = .unavailable
                return
            }
            let (inputs, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let microphone = audioEngine.inputNode
            let microphoneFormat = microphone.outputFormat(forBus: 0)
            try audioSink.prepare(from: microphoneFormat, to: analyzerFormat, sendingTo: continuation)
            microphone.installTap(onBus: 0, bufferSize: 4096, format: microphoneFormat, block: audioSink.tapBlock())
            audioEngine.prepare()
            try audioEngine.start()

            let analyzer = SpeechAnalyzer(modules: [transcriber])
            try await analyzer.start(inputSequence: inputs)
            self.analyzer = analyzer
            resultsTask = Task {
                do {
                    for try await result in transcriber.results { handle(result) }
                } catch {
                    if state == .listening {
                        stop()
                        state = .failed("Listening stopped (\(error.localizedDescription)). Tap Listen to try again.")
                    }
                }
            }
            state = .listening
        } catch {
            stop()
            state = .failed("Listening couldn't start (\(error.localizedDescription)).")
        }
    }

    func stop() {
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        audioSink.finish()
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if isOn { state = .off }
    }

    private func handle(_ result: SpeechTranscriber.Result) {
        guard state == .listening else { return }
        let text = String(result.text.characters).trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { lastHeard = text }
        guard let phraseStart = result.text.runs.compactMap(\.audioTimeRange).first?.start.seconds else { return }
        for command in spotter.newCommands(in: text, phraseStart: phraseStart) {
            onCommand(command)
        }
    }
}

/// Converts microphone audio to the format the speech model wants and passes it on. The
/// microphone delivers audio on its own thread, so everything here is guarded by a lock.
nonisolated final class AnalyzerAudioSink: @unchecked Sendable {
    // Unchecked: every stored property is only read or written while holding `lock`.
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var outputFormat: AVAudioFormat?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?

    func prepare(
        from inputFormat: AVAudioFormat, to outputFormat: AVAudioFormat,
        sendingTo continuation: AsyncStream<AnalyzerInput>.Continuation
    ) throws {
        let converter = inputFormat == outputFormat ? nil : AVAudioConverter(from: inputFormat, to: outputFormat)
        if inputFormat != outputFormat && converter == nil { throw CocoaError(.featureUnsupported) }
        lock.withLock {
            self.converter = converter
            self.outputFormat = outputFormat
            self.continuation = continuation
        }
    }

    func finish() {
        lock.withLock {
            continuation?.finish()
            continuation = nil
            converter = nil
        }
    }

    /// The block the microphone calls with each piece of audio.
    func tapBlock() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            lock.withLock {
                guard let continuation, let converted = convert(buffer) else { return }
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }
    }

    /// Must be called while holding `lock`.
    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter, let outputFormat else { return buffer }
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        let input = OneShotBuffer(buffer)
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            input.next(status)
        }
        return error == nil ? converted : nil
    }
}

/// Hands one buffer to an audio converter, then reports that no more data is ready.
nonisolated private final class OneShotBuffer: @unchecked Sendable {
    // Unchecked: used only inside one synchronous `convert` call on one thread.
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
            status.pointee = .noDataNow
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
