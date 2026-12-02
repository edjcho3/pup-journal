import AVFoundation
import CoreTransferable
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video chosen from Photos, copied to a temporary file the app can read.
nonisolated struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// Where a video to review comes from.
enum FootageSource {
    /// Any video chosen from Photos.
    case picked(PhotosPickerItem)
    /// A session recorded in the camera, kept in Photos under this identifier.
    case recording(assetID: String)

    var title: String {
        switch self {
        case .picked: "Video from Photos"
        case .recording: "Recorded session"
        }
    }
}

/// Loads a chosen video, analyzes it, and holds what the review screen shows.
@Observable
final class ClipReviewModel {
    enum State {
        case empty
        case importing
        case analyzing(progress: Double)
        case ready(ClipAnalysis, AVPlayer)
        case failed(String)
    }

    private(set) var state: State = .empty
    private var loadTask: Task<Void, Never>?
    private var movieURL: URL?

    func load(_ source: FootageSource) {
        loadTask?.cancel()
        removeMovieFile()
        state = .importing
        loadTask = Task {
            do {
                let url: URL
                switch source {
                case .picked(let item):
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                        state = .failed("That video couldn't be opened. Try choosing another one.")
                        return
                    }
                    url = movie.url
                    movieURL = movie.url  // a copy made for the app, deleted when done
                case .recording(let assetID):
                    // Read in place from Photos: there is only one copy of a recording.
                    guard let photosURL = await RecordingLibrary.videoURL(forAssetID: assetID) else {
                        state = .failed("This recording is no longer in your Photos, so it can't be played.")
                        return
                    }
                    url = photosURL
                }
                state = .analyzing(progress: 0)
                let analysis = try await ClipAnalyzer.analyze(url) { fraction in
                    Task { @MainActor in self.updateProgress(fraction) }
                }
                if analysis.framesWithDog == 0 {
                    state = .failed("No dog was found in this video. Try a clip where your dog's whole body is visible.")
                } else {
                    state = .ready(analysis, AVPlayer(url: url))
                }
            } catch is CancellationError {
                // A newer video was chosen or the screen closed; nothing to show.
            } catch {
                state = .failed("Something went wrong reading this video (\(error.localizedDescription)). Try another one.")
            }
        }
    }

    /// Stops any work in progress and deletes the copied video, for when the screen closes.
    func cancel() {
        loadTask?.cancel()
        loadTask = nil
        removeMovieFile()
    }

    private func updateProgress(_ fraction: Double) {
        if case .analyzing = state { state = .analyzing(progress: fraction) }
    }

    private func removeMovieFile() {
        if let movieURL { try? FileManager.default.removeItem(at: movieURL) }
        movieURL = nil
    }
}
