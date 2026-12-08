import SwiftUI

/// The live camera's Teach controls, in place of the command table: record a training clip and
/// tap what the dog is doing as it changes, so the app can learn from it.
struct TeachPanel: View {
    /// The clip being recorded, or nil before Record clip is tapped.
    let recorder: TrainingClipRecorder?
    /// Walking, Chewing and the trainer's commands.
    let activities: [String]
    let isSaving: Bool
    let onRecord: () -> Void
    let onShowClips: () -> Void
    /// Shown briefly after Undo, such as "Removed Sitting".
    @State private var undoMessage: String?

    private let positionColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
    private let activityColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RecordButton(
                    startedAt: recorder?.startedAt, isSaving: isSaving, title: "Record clip", action: onRecord)
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    let undone = recorder?.undo()
                    showUndoMessage(undone.map { "Removed \($0)" } ?? "Nothing to undo")
                }
                .buttonStyle(.bordered)
                .disabled(!(recorder?.labels.canUndo ?? false))
                Spacer(minLength: 0)
                Button("Clips", systemImage: "tray.full", action: onShowClips)
                    .buttonStyle(.bordered)
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
                .animation(.default, value: hint)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Position").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: positionColumns, spacing: 6) {
                        ForEach(TaughtPosition.allCases, id: \.self) { position in
                            labelButton(position.label, isOn: recorder?.labels.currentPosition == position) {
                                recorder?.tapPosition(position)
                            }
                        }
                        labelButton("Unclear", isOn: recorder != nil && recorder?.labels.currentPosition == nil) {
                            recorder?.tapPosition(nil)
                        }
                    }
                    Text("Doing (any number at once)")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, 4)
                    LazyVGrid(columns: activityColumns, spacing: 6) {
                        ForEach(activities, id: \.self) { activity in
                            labelButton(activity, isOn: recorder?.labels.activeActivities.contains(activity) ?? false) {
                                recorder?.toggleActivity(activity)
                            }
                        }
                    }
                }
            }
            .disabled(recorder == nil)
        }
    }

    private var hint: String {
        if let undoMessage { return undoMessage }
        if recorder == nil { return "Tap Record clip, then tap what your dog is doing each time it changes." }
        return "Tap a position when your dog changes. Unclear when you can't tell or it's out of view."
    }

    private func labelButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn ? Color.white : Color.primary)
        .background(isOn ? Color.accentColor : Color.secondary.opacity(0.12), in: .rect(cornerRadius: 10))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func showUndoMessage(_ text: String) {
        undoMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            if undoMessage == text { undoMessage = nil }
        }
    }
}
