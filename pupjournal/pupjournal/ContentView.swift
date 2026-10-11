import SwiftUI

/// The places the home page leads to.
enum AppScreen: Hashable {
    case liveCamera
    case videoReview
}

struct ContentView: View {
    var body: some View {
        NavigationStack {
            HomeView()
                .navigationDestination(for: AppScreen.self) { screen in
                    switch screen {
                    case .liveCamera: LiveCameraScreen()
                    case .videoReview: VideoReviewScreen()
                    }
                }
        }
    }
}

/// The first screen: what the app does, and the two ways to use it.
struct HomeView: View {
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "pawprint.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Pup Journal")
                .font(.largeTitle.bold())
            Text("See what your dog's body is telling you.")
                .foregroundStyle(.secondary)
            Spacer()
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
}
