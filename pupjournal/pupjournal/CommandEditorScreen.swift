import SwiftData
import SwiftUI

/// Lets the trainer add, rename, reorder and delete commands, and set the words they say.
struct CommandEditorScreen: View {
    @Query(sort: \TrainingCommand.sortOrder) private var commands: [TrainingCommand]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var newCommand: TrainingCommand?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(commands) { command in
                        NavigationLink {
                            CommandDetailForm(command: command)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(command.name)
                                Text(subtitle(for: command))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: delete)
                    .onMove(perform: move)
                } footer: {
                    Text("Set the words you say for each command. Automatic mode listens for them.")
                }
            }
            .navigationTitle("Commands")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $newCommand) { CommandDetailForm(command: $0) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .bottomBar) {
                    Button("Add command", systemImage: "plus") { addCommand() }
                        .labelStyle(.titleAndIcon)
                }
            }
        }
    }

    private func subtitle(for command: TrainingCommand) -> String {
        let words = command.spokenWords.isEmpty ? "no words yet" : command.spokenWords.map { "“\($0)”" }.joined(separator: ", ")
        return "\(words) · \(command.detectableAction.label)"
    }

    private func addCommand() {
        let command = TrainingCommand(
            name: "New command", spokenWords: [], sortOrder: (commands.last?.sortOrder ?? -1) + 1)
        modelContext.insert(command)
        newCommand = command
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets { modelContext.delete(commands[index]) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var reordered = commands
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, command) in reordered.enumerated() { command.sortOrder = index }
    }
}

/// Edits one command's name, spoken words and what the camera checks for.
struct CommandDetailForm: View {
    @Bindable var command: TrainingCommand
    @State private var wordsText = ""

    var body: some View {
        Form {
            Section("Name") {
                TextField("Command name", text: $command.name)
                if command.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Give this command a name.").font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                TextField("For example: sit, sitz", text: $wordsText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Words you say")
            } footer: {
                Text("Separate different words with commas.")
            }
            Section {
                Picker("Camera checks for", selection: $command.detectableAction) {
                    ForEach(DetectableAction.allCases, id: \.self) { Text($0.label) }
                }
            } footer: {
                Text("In automatic mode the camera can count Sitting and Lying down by itself. Other commands are counted by tapping.")
            }
        }
        .navigationTitle(command.name.isEmpty ? "Command" : command.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { wordsText = command.spokenWords.joined(separator: ", ") }
        .onChange(of: wordsText) { _, text in command.spokenWords = TrainingCommand.spokenWords(from: text) }
        .onDisappear {
            if command.name.trimmingCharacters(in: .whitespaces).isEmpty { command.name = "Untitled command" }
        }
    }
}
