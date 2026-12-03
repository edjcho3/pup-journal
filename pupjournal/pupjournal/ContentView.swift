import SwiftData
import SwiftUI

/// The places the home page leads to.
enum AppScreen: Hashable, CaseIterable {
    case trainingSessions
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
                    case .trainingSessions: TrainingSessionsScreen()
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
    /// The help page opens by itself the first time the app is used.
    @AppStorage("hasSeenHelp") private var hasSeenHelp = false
    @State private var isShowingHelp = false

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
            NavigationLink(value: AppScreen.liveCamera) {
                HomeOption(title: "Open camera", detail: "Train with voice commands", systemImage: "camera")
            }
            NavigationLink(value: AppScreen.trainingSessions) {
                HomeOption(title: "Training sessions", detail: "See and log each day's training", systemImage: "calendar")
            }
            NavigationLink(value: AppScreen.videoReview) {
                HomeOption(title: "Review footage", detail: "Your recorded sessions and clips from Photos", systemImage: "film")
            }
            Spacer()
        }
        .padding()
        .buttonStyle(.plain)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Icon and word together, so a first-time user knows what it is.
                Button { isShowingHelp = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "questionmark.circle")
                        Text("Help")
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingHelp) { hasSeenHelp = true } content: { HelpScreen() }
        .onAppear { if !hasSeenHelp { isShowingHelp = true } }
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
        .modelContainer(for: [TrainingCommand.self, RepRecord.self, CommandAttempt.self, SessionRecording.self], inMemory: true)
}
