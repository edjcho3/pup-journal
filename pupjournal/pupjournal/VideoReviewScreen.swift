import PhotosUI
import SwiftData
import SwiftUI

/// Review footage: the training sessions recorded in the camera, newest first, and any other
/// video from Photos. Choosing one analyzes it and plays it back with the dog's skeleton.
struct VideoReviewScreen: View {
    @Query(sort: \SessionRecording.date, order: .reverse) private var recordings: [SessionRecording]
    @State private var pickedItem: PhotosPickerItem?

    var body: some View {
        List {
            Section {
                PhotosPicker(selection: $pickedItem, matching: .videos, preferredItemEncoding: .current) {
                    Label("Choose a video from Photos", systemImage: "photo.on.rectangle")
                }
            } footer: {
                Text("The app finds your dog's ears, eyes, nose, legs and tail in every frame.")
            }
            Section("Recorded sessions") {
                if recordings.isEmpty {
                    Text("No recordings yet. Tap Record in the camera to film a training session.")
                        .foregroundStyle(.secondary)
                }
                ForEach(recordings) { recording in
                    NavigationLink {
                        FootageReviewScreen(source: .recording(assetID: recording.photosAssetID))
                    } label: {
                        RecordingRow(recording: recording, showsDay: true)
                    }
                }
            }
        }
        .navigationTitle("Review footage")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $pickedItem) { item in
            FootageReviewScreen(source: .picked(item))
        }
    }
}

/// One recorded session in a list: when it was filmed and how long it is.
struct RecordingRow: View {
    let recording: SessionRecording
    /// Include the date, for lists that span several days.
    var showsDay = false

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                if showsDay {
                    Text(recording.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.headline)
                }
                Text(recording.summary).foregroundStyle(showsDay ? .secondary : .primary)
            }
        } icon: {
            Image(systemName: "video.fill").foregroundStyle(.tint)
        }
    }
}

/// Analyzes one video and plays it back with the dog's skeleton.
struct FootageReviewScreen: View {
    let source: FootageSource
    @State private var model = ClipReviewModel()

    var body: some View {
        screen
            .navigationTitle(source.title)
            .navigationBarTitleDisplayMode(.inline)
            .task { model.load(source) }
            .onDisappear { model.cancel() }
    }

    @ViewBuilder private var screen: some View {
        switch model.state {
        case .empty, .importing:
            ProgressView("Opening video…")
        case .analyzing(let progress):
            VStack(spacing: 12) {
                ProgressView(value: progress)
                Text("Finding your dog… \(Int(progress * 100))%")
                    .foregroundStyle(.secondary)
            }
            .padding(40)
        case .ready(let analysis, let player):
            ClipReviewView(analysis: analysis, player: player)
        case .failed(let message):
            ContentUnavailableView("Couldn't analyze that video", systemImage: "exclamationmark.triangle", description: Text(message))
        }
    }
}

#Preview {
    NavigationStack { VideoReviewScreen() }
        .modelContainer(for: SessionRecording.self, inMemory: true)
}
