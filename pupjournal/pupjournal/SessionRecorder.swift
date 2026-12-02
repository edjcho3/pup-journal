import AVFoundation
import Foundation

/// A finished recording, waiting to be saved to Photos.
nonisolated struct RecordedVideo: Sendable {
    let url: URL
    let duration: TimeInterval
}

/// Writes the live camera's frames to a video file while a session is being recorded.
/// Every method runs on the camera's frame queue, the same queue that delivers frames.
nonisolated final class SessionRecorder: @unchecked Sendable {
    // Unchecked: the writer and its input aren't Sendable, but they are only touched on `queue`.
    private let queue: DispatchQueue
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var firstFrameTime: CMTime?
    private var lastFrameTime: CMTime?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    /// Starts a new video. Frames appended from now on are written to it.
    func start() {
        queue.async { [self] in
            let url = URL.temporaryDirectory.appending(path: "session-\(UUID().uuidString).mov")
            writer = try? AVAssetWriter(outputURL: url, fileType: .mov)
            input = nil
            firstFrameTime = nil
            lastFrameTime = nil
        }
    }

    /// Adds one camera frame to the video being recorded, if any. Call on the frame queue.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard let writer else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if input == nil {
            // The video's size comes from the first frame, which is already upright.
            guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let newInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: [
                    // HEVC keeps the file about half the size of H.264 at the same quality.
                    AVVideoCodecKey: AVVideoCodecType.hevc,
                    AVVideoWidthKey: CVPixelBufferGetWidth(pixels),
                    AVVideoHeightKey: CVPixelBufferGetHeight(pixels),
                ])
            newInput.expectsMediaDataInRealTime = true
            guard writer.canAdd(newInput) else { return }
            writer.add(newInput)
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: time)
            input = newInput
            firstFrameTime = time
        }
        // A frame that arrives while the encoder is busy is skipped rather than held up.
        guard let input, writer.status == .writing, input.isReadyForMoreMediaData else { return }
        if input.append(sampleBuffer) { lastFrameTime = time }
    }

    /// Finishes the video and returns it, or nil if nothing was recorded.
    func stop() async -> RecordedVideo? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let writer, let input, let first = firstFrameTime, let last = lastFrameTime else {
                    self.writer?.cancelWriting()
                    reset()
                    continuation.resume(returning: nil)
                    return
                }
                reset()
                input.markAsFinished()
                writer.finishWriting {
                    let finished = writer.status == .completed
                    continuation.resume(
                        returning: finished
                            ? RecordedVideo(url: writer.outputURL, duration: (last - first).seconds) : nil)
                }
            }
        }
    }

    private func reset() {
        writer = nil
        input = nil
        firstFrameTime = nil
        lastFrameTime = nil
    }
}
