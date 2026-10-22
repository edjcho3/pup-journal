import SwiftData
import SwiftUI

/// Manual training log for one day: pick a command and tap Mark & reward each time the dog
/// does it. Each rep is saved to that day in the Training sessions calendar.
struct TrainingSessionScreen: View {
    /// The calendar day the reps are logged on.
    let day: DateComponents
    @Query(sort: \TrainingCommand.sortOrder) private var commands: [TrainingCommand]
    @AppStorage("dogName") private var dogName = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var session = TrainingSessionModel()
    @State private var selectedCommandName: String?
    @State private var summary: SessionSummary?
    @State private var isEditingCommands = false

    private var selectedCommand: String? {
        // Fall back to the first command if the selected one was renamed or deleted.
        if let selectedCommandName, commands.contains(where: { $0.name == selectedCommandName }) {
            return selectedCommandName
        }
        return commands.first?.name
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                commandPicker
                markButton
                repTable
                sessionLog
                Button("End session & see summary") { summary = session.summary() }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                    .disabled(session.reps.isEmpty)
            }
            .padding()
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit commands", systemImage: "list.bullet") { isEditingCommands = true }
            }
        }
        .sheet(isPresented: $isEditingCommands) { CommandEditorScreen() }
        .sheet(item: $summary) { summary in
            SessionSummaryView(summary: summary, dogName: dogName) {
                self.summary = nil
                dismiss()
            } onNewSession: {
                self.summary = nil
                session = TrainingSessionModel()
            }
        }
    }

    private var navigationTitle: String {
        guard TrainingHistory.dayKey(day) != TrainingHistory.dayKey(.now),
            let date = Calendar.current.date(from: day)
        else { return "Log today's training" }
        return "Log \(date.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            TextField("Your dog's name", text: $dogName)
                .font(.title2.bold())
                .textInputAutocapitalization(.words)
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(TrainingSessionModel.clockText(session.elapsed))
                    .font(.title2.monospacedDigit())
            }
            Button(session.isRunning ? "Pause" : "Start", systemImage: session.isRunning ? "pause.fill" : "play.fill") {
                session.isRunning ? session.pause() : session.start()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
        }
    }

    private var commandPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pick the command you're practicing")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if commands.isEmpty {
                Text("No commands yet. Tap Edit commands to add one.")
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(commands) { command in
                    let isSelected = command.name == selectedCommand
                    Button(command.name) { selectedCommandName = command.name }
                        .font(.body.weight(isSelected ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                        .foregroundStyle(isSelected ? .white : .primary)
                }
            }
        }
    }

    private var markButton: some View {
        VStack(spacing: 6) {
            Button {
                if let selectedCommand {
                    let rep = session.markRep(for: selectedCommand)
                    RepRecord.save(rep, on: TrainingHistory.loggingDate(for: day), source: .manual, in: modelContext)
                }
            } label: {
                VStack(spacing: 2) {
                    Text("Mark & reward").font(.title2.bold())
                    Text(selectedCommand.map { "Count a rep of \($0)" } ?? "Pick a command first")
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, minHeight: 80)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedCommand == nil)
            .sensoryFeedback(.success, trigger: session.reps.count) { old, new in new > old }

            HStack {
                Text("Tap the moment your dog gets it right, just before the treat.")
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    if let rep = session.undoLastRep() { RepRecord.delete(repID: rep.id, in: modelContext) }
                }
                    .disabled(session.reps.isEmpty)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var repTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Reps").font(.headline)
            ForEach(commands) { command in
                HStack {
                    Text(command.name)
                    Spacer()
                    Text("\(session.count(for: command.name))").monospacedDigit()
                }
                .foregroundStyle(session.count(for: command.name) > 0 ? .primary : .secondary)
                Divider()
            }
        }
    }

    private var sessionLog: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Session log").font(.headline)
            if session.reps.isEmpty {
                Text("No reps yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(session.reps.enumerated().reversed()), id: \.element.id) { index, rep in
                HStack {
                    Text("\(rep.commandName), rep \(session.reps[...index].count { $0.commandName == rep.commandName })")
                    Spacer()
                    Text(TrainingSessionModel.clockText(rep.secondsIntoSession))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
        }
    }
}

/// The end-of-session screen: how long, how many reps, and which commands.
struct SessionSummaryView: View {
    let summary: SessionSummary
    let dogName: String
    let onDone: () -> Void
    let onNewSession: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Duration", value: TrainingSessionModel.clockText(summary.duration))
                    LabeledContent("Total reps", value: "\(summary.totalReps)")
                    LabeledContent("Commands practiced", value: "\(summary.repsByCommand.count)")
                }
                Section("Reps by command") {
                    ForEach(summary.repsByCommand, id: \.name) { entry in
                        LabeledContent(entry.name, value: "\(entry.count)")
                    }
                }
            }
            .navigationTitle(dogName.isEmpty ? "Session summary" : "\(dogName)'s session")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
                ToolbarItem(placement: .bottomBar) { Button("Start a new session", action: onNewSession) }
            }
        }
        .interactiveDismissDisabled()
    }
}
