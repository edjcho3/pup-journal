import AVFoundation
import Foundation
import Testing

@testable import pupjournal

@MainActor
struct RecordingJournalTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private func recording(_ day: Int, _ hour: Int) -> SessionRecording {
        SessionRecording(date: date(day, hour), duration: 60, photosAssetID: "asset-\(day)-\(hour)")
    }

    @Test func aDayShowsOnlyItsOwnRecordingsEarliestFirst() {
        let all = [recording(30, 18), recording(29, 9), recording(30, 8)]
        let shown = TrainingHistory.recordings(on: DateComponents(year: 2026, month: 11, day: 30), in: all, calendar: calendar)
        #expect(shown.map(\.photosAssetID) == ["asset-30-8", "asset-30-18"])
    }

    @Test func aDayWithOnlyARecordingGetsACalendarDot() {
        let days = TrainingHistory.recordedDays(in: [recording(29, 9)], calendar: calendar)
        #expect(days == [DateComponents(year: 2026, month: 11, day: 29)])
    }
}

struct SessionRecorderTests {
    /// One blank portrait camera frame at `seconds`.
    private func frame(at seconds: Double) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 360, 640, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let image = try #require(pixels)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: try #require(format), sampleTiming: &timing,
            sampleBufferOut: &sample)
        return try #require(sample)
    }

    @Test func recordingASecondOfFramesMakesAPlayableVideo() async throws {
        let queue = DispatchQueue(label: "test.frames")
        let recorder = SessionRecorder(queue: queue)
        recorder.start()
        for index in 0...30 {
            let sample = try frame(at: Double(index) / 30)
            queue.sync { recorder.append(sample) }
            try await Task.sleep(for: .milliseconds(10))  // frames arrive over time, as from the camera
        }
        let video = try #require(await recorder.stop())
        defer { try? FileManager.default.removeItem(at: video.url) }
        #expect(video.duration > 0.9)
        let asset = AVURLAsset(url: video.url)
        #expect(try await asset.load(.duration).seconds > 0.9)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
    }

    @Test func stoppingBeforeAnyFrameArrivesSavesNothing() async {
        let recorder = SessionRecorder(queue: DispatchQueue(label: "test.frames"))
        recorder.start()
        #expect(await recorder.stop() == nil)
    }
}
