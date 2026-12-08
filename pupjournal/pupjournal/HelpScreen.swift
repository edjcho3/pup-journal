import SwiftUI

/// One feature's help: what it is for and how to start it, so a first-time user knows the
/// goal of each screen (from early users' feedback).
struct HelpTopic: Identifiable {
    let screen: AppScreen
    let title: String
    let systemImage: String
    let goal: String
    let steps: [String]
    let tip: String

    var id: AppScreen { screen }

    /// In the order the home screen shows the features.
    static let all: [HelpTopic] = [
        HelpTopic(
            screen: .liveCamera, title: "Open camera", systemImage: "camera",
            goal: "Train your dog live. The app hears your commands, shows your dog's position, and counts reps.",
            steps: [
                "Prop your phone at your dog's height, about 1–2 metres to the side.",
                "Tap Listen for my commands and say a command, like “Cosmo, sit”. “Waiting for Sit” appears for 10 seconds.",
                "When your dog does it, tap + next to that command. Tapped by mistake? Tap −.",
                "Tap Record to film the session. Tap Stop to save it to your Photos and the day's journal.",
            ],
            tip: "The line under the picture shows Standing, Sitting or Lying down, and how lively your dog is: Calm, Active or Very active. The white outline marks the dog being read; the skeleton button at the top shows its joints instead. If the phone points straight down at your dog, it asks you to hold it more level. Other dogs around? Tap My dog, then tap yours on the still picture, so only that dog is read and counted. Use the list button at the top to set the words you say for each command. To teach the app, tap the cap button (Teach), tap Record clip, and tap what your dog is doing each time it changes; Undo takes back the last tap. Save the clip when you stop, and send your clips to the Mac from Clips."),
        HelpTopic(
            screen: .trainingSessions, title: "Training sessions", systemImage: "calendar",
            goal: "Your training journal: see which days you trained and what your dog did each day.",
            steps: [
                "A green dot marks each day you trained.",
                "Tap a day to see every command, how many reps, and any sessions you recorded.",
                "Commands the app heard you say also show how often your dog did them and how fast. Below the day, the month's summary compares each command with the month before.",
                "Trained without the app? Tap Log training to add reps by hand, for today or any past day.",
            ],
            tip: "Reps you count in the camera are saved here automatically."),
        HelpTopic(
            screen: .videoReview, title: "Review footage", systemImage: "film",
            goal: "Look back at a video of your dog and see what its body was doing.",
            steps: [
                "Tap a session you recorded in the camera, or tap Choose a video from Photos.",
                "Wait while the app finds your dog. Colored dots mark the ears, eyes, nose, legs and tail, and the position shows below.",
                "Two dogs in the video? Tap Choose my dog, then tap yours to follow only that one.",
            ],
            tip: "Positions read best in videos filmed from the side, at your dog's height."),
    ]
}

/// "How Pup Journal works": shown the first time the app opens, and from the Help button.
struct HelpScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Pup Journal helps you train your dog: it hears your commands, watches your dog's position, and keeps a journal of every rep.")
                        .foregroundStyle(.secondary)
                    ForEach(HelpTopic.all) { topic in
                        HelpTopicSection(topic: topic)
                    }
                    Text("You can open this again any time with the Help button on the home screen.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("How Pup Journal works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    dismiss()
                } label: {
                    Text("Got it").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .background(.bar)
            }
        }
    }
}

/// One feature's goal, steps and tip.
struct HelpTopicSection: View {
    let topic: HelpTopic

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(topic.title, systemImage: topic.systemImage)
                .font(.title3.bold())
                .foregroundStyle(.tint)
            Text(topic.goal)
            ForEach(Array(topic.steps.enumerated()), id: \.offset) { number, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(number + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(step)
                }
            }
            Label(topic.tip, systemImage: "lightbulb")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
    }
}

#Preview {
    HelpScreen()
}
