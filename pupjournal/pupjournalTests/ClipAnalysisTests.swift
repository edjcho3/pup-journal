import CoreGraphics
import Testing

@testable import pupjournal

/// Checks that playback shows the skeleton analyzed for the moment on screen.
struct ClipAnalysisTests {
    /// A 1-second clip sampled 10 times; each frame's dog has its nose at x = frame number / 10,
    /// so a test can tell which frame it got back.
    let analysis = ClipAnalysis(
        frames: (0..<10).map { index in
            PoseFrame(
                time: Double(index) / 10,
                dogs: [DogPose(joints: [.nose: CGPoint(x: Double(index) / 10, y: 0.5)])])
        },
        framesPerSecond: 10,
        videoSize: CGSize(width: 1080, height: 1920))

    private func frameNumber(at seconds: Double) -> Int? {
        guard let nose = analysis.frame(at: seconds)?.dogs.first?.joints[.nose] else { return nil }
        return Int((nose.x * 10).rounded())
    }

    @Test func picksTheFrameClosestToThePlaybackTime() {
        #expect(frameNumber(at: 0) == 0)
        #expect(frameNumber(at: 0.31) == 3)
        #expect(frameNumber(at: 0.36) == 4)
    }

    @Test func staysOnTheEndFramesWhenScrubbingPastTheClip() {
        #expect(frameNumber(at: -1) == 0)
        #expect(frameNumber(at: 5) == 9)
    }

    @Test func showsNothingForAnUnknownTime() {
        // AVPlayer reports NaN before a video has loaded.
        #expect(analysis.frame(at: .nan) == nil)
    }

    @Test func showsNothingWhenTheClipHasNoFrames() {
        let empty = ClipAnalysis(frames: [], framesPerSecond: 10, videoSize: .zero)
        #expect(empty.frame(at: 0) == nil)
    }

    @Test func countsOnlyFramesWhereADogWasFound() {
        let mixed = ClipAnalysis(
            frames: [
                PoseFrame(time: 0, dogs: []),
                PoseFrame(time: 0.1, dogs: [DogPose(joints: [:])]),
            ],
            framesPerSecond: 10, videoSize: .zero)
        #expect(mixed.framesWithDog == 1)
    }
}
