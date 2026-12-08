import SwiftUI
import UIKit

/// The training clips recorded in Teach mode: what each one labeled, deleting them, and sending
/// them all to the Mac, where the position reader is retrained.
struct TrainingClipsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var clips: [TrainingClip] = []
    @State private var zipToSend: SendableFile?
    @State private var isPreparing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if clips.isEmpty {
                    ContentUnavailableView(
                        "No training clips yet", systemImage: "tray",
                        description: Text("In the live camera, turn on Teach, tap Record clip, and tap what your dog is doing."))
                } else {
                    List {
                        Section {
                            ForEach(clips) { clip in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(clip.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.headline)
                                    Text("\(Duration.seconds(clip.duration).formatted(.time(pattern: .minuteSecond))) · \(clip.summary)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .onDelete { offsets in
                                for index in offsets { TrainingClipStore.delete(clips[index].id) }
                                clips.remove(atOffsets: offsets)
                            }
                        } footer: {
                            Text("Swipe left on a clip to delete it.")
                        }
                    }
                }
            }
            .navigationTitle("Training clips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isPreparing ? "Preparing…" : "Send to Mac", systemImage: "square.and.arrow.up") {
                        Task { await prepareZip() }
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(clips.isEmpty || isPreparing)
                }
            }
            .alert("Couldn't prepare the clips", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(item: $zipToSend) { file in
                ShareSheet(items: [file.url])
            }
            .onAppear { clips = TrainingClipStore.all() }
        }
    }

    private func prepareZip() async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            let url = try await Task.detached { try TrainingClipStore.zipForSending() }.value
            zipToSend = SendableFile(url: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// A file ready to share, for presenting the share sheet.
struct SendableFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet (AirDrop, Files, …) for some files.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
