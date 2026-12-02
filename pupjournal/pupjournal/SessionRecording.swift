import AVFoundation
import Foundation
import Photos
import SwiftData

/// A training session filmed in the live camera. The video itself is kept once, in Photos;
/// this keeps a link to it so the session shows up in the journal and on Review footage.
@Model
final class SessionRecording {
    @Attribute(.unique) var id: UUID
    var date: Date
    var duration: TimeInterval
    /// Photos' identifier for the video.
    var photosAssetID: String

    init(id: UUID = UUID(), date: Date, duration: TimeInterval, photosAssetID: String) {
        self.id = id
        self.date = date
        self.duration = duration
        self.photosAssetID = photosAssetID
    }

    /// "4:05 PM · 2 min 14 s"
    var summary: String {
        let length = Duration.seconds(duration.rounded()).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        return "\(date.formatted(date: .omitted, time: .shortened)) · \(length)"
    }
}

extension TrainingHistory {
    /// Every day with at least one recorded session.
    static func recordedDays(in recordings: [SessionRecording], calendar: Calendar = .current) -> Set<DateComponents> {
        Set(recordings.map { dayKey($0.date, calendar: calendar) })
    }

    /// The sessions recorded on `day`, earliest first.
    static func recordings(
        on day: DateComponents, in recordings: [SessionRecording], calendar: Calendar = .current
    ) -> [SessionRecording] {
        let key = dayKey(day)
        return recordings.filter { dayKey($0.date, calendar: calendar) == key }.sorted { $0.date < $1.date }
    }
}

/// Saves recorded sessions to Photos and finds them again.
enum RecordingLibrary {
    /// Asks for Photos access if needed. True when videos can be saved and played back.
    static func requestAccess() async -> Bool {
        switch await PHPhotoLibrary.requestAuthorization(for: .readWrite) {
        case .authorized, .limited: true
        default: false
        }
    }

    /// Moves the video into Photos (so it isn't stored twice) and returns its Photos identifier.
    static func save(_ video: RecordedVideo) async throws -> String {
        var assetID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: video.url, options: options)
            assetID = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let assetID else { throw CocoaError(.fileWriteUnknown) }
        return assetID
    }

    /// A file the app can read for the recorded video, or nil if it is no longer in Photos.
    static func videoURL(forAssetID assetID: String) async -> URL? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            return nil
        }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true  // the video may be in iCloud
        options.deliveryMode = .highQualityFormat
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                continuation.resume(returning: (avAsset as? AVURLAsset)?.url)
            }
        }
    }
}
