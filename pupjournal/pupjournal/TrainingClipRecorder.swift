import CoreGraphics
import Foundation
import Observation
import UIKit

/// Records a training clip from the live camera: what the camera sees about 15 times a second,
/// a small picture twice a second, and the label buttons Edward taps.
@Observable
final class TrainingClipRecorder {
    /// Pictures are for teaching the app to read whole scenes later (toys, couch, window), so the
    /// whole frame is kept, small.
    static let secondsBetweenPictures = 0.5
    static let pictureSize = CGSize(width: 360, height: 640)

    let id = UUID()
    let startedAt = Date.now
    private(set) var labels = TeachingLabels()
    private(set) var samples: [TrainingClipSample] = []
    private var lastPictureTime = -Double.infinity

    var elapsed: Double { Date.now.timeIntervalSince(startedAt) }

    /// True when it's time for another picture.
    var wantsPicture: Bool { elapsed - lastPictureTime >= Self.secondsBetweenPictures }

    func tapPosition(_ position: TaughtPosition?) { labels.tapPosition(position, at: elapsed) }
    func toggleActivity(_ activity: String) { labels.toggleActivity(activity, at: elapsed) }
    @discardableResult func undo() -> String? { labels.undo() }

    /// Adds what the camera saw in one frame, with its picture when one was taken.
    func add(dog: DogPose?, tiltDown: Double?, frameSize: CGSize, picture: CGImage?) {
        let time = elapsed
        var sample = TrainingClipSample(
            time: time, tiltDown: tiltDown, aspectRatio: frameSize.height / max(frameSize.width, 1), dog: dog)
        if let picture, wantsPicture, let small = Self.shrunk(picture),
            let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.6)
        {
            let name = String(format: "%06.2f.jpg", time)
            let file = TrainingClipStore.folder(for: id).appending(path: name)
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try jpeg.write(to: file)
                sample.picture = name
                lastPictureTime = time
            } catch {
                // A missing picture only loses that picture; the skeleton and labels are kept.
            }
        }
        samples.append(sample)
    }

    /// The finished clip, with each moment's labels filled in from the taps.
    func finish() -> TrainingClip {
        let duration = elapsed
        let labeled = samples.map { sample in
            var sample = sample
            sample.position = labels.trainingPosition(at: sample.time)
            sample.activities = labels.activities(at: sample.time).sorted()
            return sample
        }
        return TrainingClip(id: id, date: startedAt, duration: duration, labels: labels, samples: labeled)
    }

    /// Throws away the pictures saved so far.
    func discard() {
        TrainingClipStore.delete(id)
    }

    private static func shrunk(_ image: CGImage) -> CGImage? {
        let scale = min(pictureSize.width / Double(image.width), pictureSize.height / Double(image.height), 1)
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
