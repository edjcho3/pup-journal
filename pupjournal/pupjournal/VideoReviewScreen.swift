import PhotosUI
import SwiftUI

/// Lets the user choose a video, analyzes it, and plays it back with the dog's skeleton.
struct VideoReviewScreen: View {
    @State private var model = ClipReviewModel()
    @State private var pickedItem: PhotosPickerItem?

    var body: some View {
        screen
            .navigationTitle("Review a video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if case .ready = model.state {
                    ToolbarItem(placement: .primaryAction) {
                        videoPicker(label: "Choose another video")
                    }
                }
            }
            .onDisappear { model.cancel() }
            .onChange(of: pickedItem) { _, item in
                guard let item else { return }
                model.load(item)
                pickedItem = nil  // so choosing the same video again still reloads it
            }
    }

    @ViewBuilder private var screen: some View {
        switch model.state {
        case .empty:
            ContentUnavailableView {
                Label("No video yet", systemImage: "pawprint")
            } description: {
                Text("Choose a video of your dog. The app finds its ears, eyes, nose, legs and tail in every frame.")
            } actions: {
                videoPicker(label: "Choose a video").buttonStyle(.borderedProminent)
            }
        case .importing:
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
                .id(ObjectIdentifier(player))  // a new video starts with no dog chosen
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't analyze that video", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                videoPicker(label: "Choose a video").buttonStyle(.borderedProminent)
            }
        }
    }

    private func videoPicker(label: String) -> some View {
        PhotosPicker(selection: $pickedItem, matching: .videos, preferredItemEncoding: .current) {
            Label(label, systemImage: "photo.on.rectangle")
        }
    }
}

#Preview {
    NavigationStack { VideoReviewScreen() }
}
