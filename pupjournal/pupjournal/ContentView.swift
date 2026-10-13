import SwiftData
import SwiftUI

/// The places the home page leads to.
enum AppScreen: Hashable {
    case training
    case liveCamera
    case videoReview
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        NavigationStack {
            HomeView()
                .navigationDestination(for: AppScreen.self) { screen in
                    switch screen {
                    case .training: TrainingSessionScreen()
                    case .liveCamera: LiveCameraScreen()
                    case .videoReview: VideoReviewScreen()
                    }
                }
        }
        .task {
            // Starter commands only fail to save if storage is broken; the editor still lets
            // the trainer add commands by hand, so the app keeps working.
            try? TrainingCommand.insertStarterCommandsIfEmpty(in: modelContext)
        }
    }
}

/// The first screen: what the app does, and the ways to use it.
struct HomeView: View {
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "pawprint.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Pup Journal")
                .font(.largeTitle.bold())
            Text("Train your dog and see what its body is telling you.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            NavigationLink(value: AppScreen.training) {
                HomeOption(title: "Start training", detail: "Count reps for each command", systemImage: "checklist")
            }
            NavigationLink(value: AppScreen.liveCamera) {
                HomeOption(title: "Open camera", detail: "Watch your dog live", systemImage: "camera")
            }
            NavigationLink(value: AppScreen.videoReview) {
                HomeOption(title: "Review a video", detail: "Analyze a clip from your Photos", systemImage: "film")
            }
            Spacer()
        }
        .padding()
        .buttonStyle(.plain)
    }
}

/// One large, labeled choice on the home page.
struct HomeOption: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding()
        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: TrainingCommand.self, inMemory: true)
}
