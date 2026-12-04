import AVFoundation
import CoreMotion
import Observation
import Synchronization
import Vision

/// What dog detection found in one camera frame.
nonisolated struct CameraFrameResult: Sendable {
    let dogs: Result<[DogPose], any Error>
    /// The upright size of the frame, used to line skeletons up with the preview.
    let frameSize: CGSize
}

/// Runs the back camera and finds every dog in each frame as it arrives.
@Observable
final class LiveCameraModel {
    enum State {
        case starting
        case running
        case denied
        case unavailable
        case failed(String)
    }

    private(set) var state: State = .starting
    private(set) var dogs: [DogPose] = []
    private(set) var frameSize = CGSize(width: 720, height: 1280)
    /// The steady position of the main dog in view, or nil when it can't be read.
    private(set) var posture: DogPosture?
    /// How far the phone points below level, in degrees, or nil if the sensors aren't available.
    private(set) var tiltDown: Double?
    private let motion = CMMotionManager()
    // The camera delivers about 15 analyzed frames a second, so this is also about half a second.
    private var postureSmoother = PostureSmoother(window: 8, needed: 5)
    /// How lively the main dog in view is, or nil when it was seen too little to tell. Read at
    /// any phone angle, since it measures movement, not position.
    private(set) var energy: EnergyLevel?
    private var energyMeter = EnergyMeter()

    /// When the session being recorded started, or nil when not recording.
    private(set) var recordingStartedAt: Date?
    var isRecording: Bool { recordingStartedAt != nil }

    private let runner = CameraSessionRunner()
    private let frameQueue: DispatchQueue
    private let recorder: SessionRecorder
    private var frameProcessor: CameraFrameProcessor?

    var session: AVCaptureSession { runner.session }

    init() {
        frameQueue = DispatchQueue(label: "pupjournal.camera.frames")
        recorder = SessionRecorder(queue: frameQueue)
    }

    /// Starts writing every camera frame to a new video.
    func startRecording() {
        guard !isRecording else { return }
        recorder.start()
        recordingStartedAt = .now
    }

    /// Stops recording and returns the finished video, or nil if nothing was recorded.
    func stopRecording() async -> RecordedVideo? {
        guard isRecording else { return nil }
        recordingStartedAt = nil
        return await recorder.stop()
    }

    /// Starts the camera and keeps showing what it finds until the calling task is cancelled.
    func run() async {
        guard await hasCameraPermission() else {
            state = .denied
            return
        }
        // The screen may have closed while the permission prompt was up.
        guard !Task.isCancelled else { return }
        let (results, continuation) = AsyncStream.makeStream(
            of: CameraFrameResult.self, bufferingPolicy: .bufferingNewest(1))
        guard configureSession(sendingResultsTo: continuation) else { return }

        runner.start()
        if motion.isDeviceMotionAvailable { motion.startDeviceMotionUpdates() }
        state = .running
        for await result in results {
            show(result)
        }
        stop()
    }

    func stop() {
        runner.stop()
        motion.stopDeviceMotionUpdates()
        dogs = []
        posture = nil
        energy = nil
        energyMeter = EnergyMeter()
    }

    private func hasCameraPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    private func configureSession(sendingResultsTo continuation: AsyncStream<CameraFrameResult>.Continuation) -> Bool {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input = try? AVCaptureDeviceInput(device: camera)
        else {
            state = .unavailable
            return false
        }
        let output = AVCaptureVideoDataOutput()
        // Vision is slower than the camera; drop frames that arrive while one is being analyzed.
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let processor = CameraFrameProcessor(continuation: continuation, recorder: recorder)
        output.setSampleBufferDelegate(processor, queue: frameQueue)
        frameProcessor = processor

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .hd1280x720
        guard session.canAddInput(input), session.canAddOutput(output) else {
            state = .failed("The camera couldn't be set up. Go back and try again.")
            return false
        }
        session.addInput(input)
        session.addOutput(output)
        // Deliver frames upright for a phone held in portrait.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return true
    }

    private func show(_ result: CameraFrameResult) {
        guard case .running = state else { return }
        switch result.dogs {
        case .success(let found):
            dogs = found
            frameSize = result.frameSize
            tiltDown = motion.deviceMotion.map { CameraAngle.tiltDownDegrees(gravityZ: $0.gravity.z) }
            // Read positions only when the phone is roughly level with the dog.
            let angleIsUsable = tiltDown.map(CameraAngle.canReadPosture(tiltDown:)) ?? true
            let mainDog = found.max { $0.joints.count < $1.joints.count }
            let aspect = frameSize.height / max(frameSize.width, 1)
            posture = postureSmoother.add(
                angleIsUsable ? mainDog.flatMap { PostureReader.posture(of: $0, aspectRatio: aspect) } : nil)
            energy = energyMeter.add(mainDog, videoSize: frameSize, at: Date.now.timeIntervalSinceReferenceDate)
        case .failure(let error):
            stop()
            state = .failed("Dog detection stopped working (\(error.localizedDescription)).")
        }
    }
}

/// Owns the capture session and starts and stops it on its own queue, because starting a
/// session blocks until the camera is running.
nonisolated final class CameraSessionRunner: @unchecked Sendable {
    // Unchecked: AVCaptureSession isn't marked Sendable, but Apple documents starting and
    // stopping it from a background queue, and this class only does so on one serial queue.
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "pupjournal.camera.session")

    func start() { queue.async { self.session.startRunning() } }
    func stop() { queue.async { self.session.stopRunning() } }
}

/// Receives camera frames on a background queue: records every frame while a session is being
/// recorded, and runs dog detection on as many as it can keep up with.
nonisolated final class CameraFrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
    private let continuation: AsyncStream<CameraFrameResult>.Continuation
    private let recorder: SessionRecorder
    // Dog detection is slower than the camera, so it runs on its own queue and frames that
    // arrive while it is busy are only recorded, not analyzed. The recording stays smooth.
    private let analysisQueue = DispatchQueue(label: "pupjournal.camera.analysis")
    private let isAnalyzing = Mutex(false)

    init(continuation: AsyncStream<CameraFrameResult>.Continuation, recorder: SessionRecorder) {
        self.continuation = continuation
        self.recorder = recorder
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        recorder.append(sampleBuffer)
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let startsAnalysis = isAnalyzing.withLock { busy in
            if busy { return false }
            busy = true
            return true
        }
        guard startsAnalysis else { return }
        nonisolated(unsafe) let frame = pixelBuffer  // read-only from here on; the camera won't reuse it while held
        analysisQueue.async { [self] in
            defer { isAnalyzing.withLock { $0 = false } }
            let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
            let handler = VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up)
            let dogs = Result { try DogPoseDetector.detectDogs(using: handler, pixels: nil) }
            continuation.yield(CameraFrameResult(dogs: dogs, frameSize: size))
        }
    }
}
