import SwiftData
import SwiftUI

@main
struct PupJournalApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [TrainingCommand.self, RepRecord.self, SessionRecording.self])
    }
}
