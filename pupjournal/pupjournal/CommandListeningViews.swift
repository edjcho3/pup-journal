import SwiftUI

/// Turns listening for spoken commands on and off, and shows what the phone heard.
struct ListenButton: View {
    let listener: CommandListener
    let onStart: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                listener.isOn ? onStop() : onStart()
            } label: {
                Label(
                    listener.isOn ? "Listening… tap to stop" : "Listen for my commands",
                    systemImage: listener.isOn ? "mic.fill" : "mic")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .symbolEffect(.pulse, isActive: listener.state == .listening)

            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            } else if listener.state == .downloadingModel {
                Text("Getting the speech model ready (first time only)…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if listener.isOn {
                Text(listener.lastHeard.isEmpty ? "Say a command, like “sit”." : "Heard: “\(listener.lastHeard)”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
    }

    private var problem: String? {
        switch listener.state {
        case .denied: "Pup Journal needs the microphone. Turn it on in Settings."
        case .unavailable: "Speech recognition isn't available in your language on this iPhone."
        case .failed(let reason): reason
        case .off, .starting, .downloadingModel, .listening: nil
        }
    }
}

/// "Waiting for Sit… 8s" with a Cancel button, shown after a command is heard.
/// If the dog was already in the command's position when it was said, it says so instead,
/// since that doesn't count as doing the command.
struct AwaitedCommandBanner: View {
    let session: TrainingSessionModel
    let dogName: String

    var body: some View {
        if let awaited = session.awaited {
            HStack {
                if awaited.dogWasAlreadyInPosition, let posture = awaited.expectedPosture {
                    let name = dogName.isEmpty ? "your dog" : dogName
                    Label(
                        "\(name.prefix(1).uppercased() + name.dropFirst()) is already \(posture.inSentence). Have \(name) stand up, then ask again.",
                        systemImage: "info.circle"
                    )
                    .font(.subheadline.weight(.semibold))
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let secondsLeft = Int((session.secondsLeftForAwaited ?? 0).rounded(.up))
                        Label("Waiting for \(awaited.commandName)… \(secondsLeft)s", systemImage: "hourglass")
                            .font(.headline)
                    }
                }
                Spacer()
                Button("Cancel") { session.cancelAwaited() }
                    .buttonStyle(.bordered)
            }
            .padding(12)
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
        }
    }
}

/// The trainer's commands with this session's counts, with − and + to adjust each one.
/// The command the app is waiting for is highlighted.
struct CommandTable: View {
    let commands: [TrainingCommand]
    let session: TrainingSessionModel
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(commands) { command in
                    CommandCounter(
                        name: command.name, count: session.count(for: command.name),
                        isAwaited: session.awaited?.commandName == command.name
                    ) {
                        onAdd(command.name)
                    } onRemove: {
                        onRemove(command.name)
                    }
                }
            }
        }
    }
}

/// One command's name and count with − and + buttons.
struct CommandCounter: View {
    let name: String
    let count: Int
    let isAwaited: Bool
    let onAdd: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Button("Remove a \(name) rep", systemImage: "minus.circle", action: onRemove)
                .disabled(count == 0)
            Text("\(count)")
                .font(.headline.monospacedDigit())
                .frame(minWidth: 22)
            Button("Add a \(name) rep", systemImage: "plus.circle.fill", action: onAdd)
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .frame(minHeight: 48)
        .background(isAwaited ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12), in: .rect(cornerRadius: 10))
        .overlay {
            if isAwaited { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2) }
        }
    }
}

/// A big green check that pops up briefly each time a rep is counted.
struct RepCountedCheck: View {
    let repCount: Int
    @State private var isShowing = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 120))
            .foregroundStyle(.white, .green)
            .shadow(radius: 8)
            .scaleEffect(isShowing ? 1 : 0.5)
            .opacity(isShowing ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .sensoryFeedback(.success, trigger: repCount) { old, new in new > old }
            .onChange(of: repCount) { old, new in
                guard new > old else { return }
                withAnimation(.spring(duration: 0.3)) { isShowing = true }
                Task {
                    try? await Task.sleep(for: .seconds(0.9))
                    withAnimation(.easeOut(duration: 0.3)) { isShowing = false }
                }
            }
    }
}
