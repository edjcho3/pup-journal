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
        case .denied: "Pup Journal needs the microphone and speech recognition. Turn them on in Settings."
        case .unavailable: "Speech recognition isn't available right now. Check your internet connection or try again later."
        case .failed(let reason): reason
        case .off, .starting, .listening: nil
        }
    }
}

/// "Waiting for Sit… 8s" with a Cancel button, shown after a command is heard.
struct AwaitedCommandBanner: View {
    let session: TrainingSessionModel

    var body: some View {
        if let awaited = session.awaited {
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let secondsLeft = Int((session.secondsLeftForAwaited ?? 0).rounded(.up))
                    Label("Waiting for \(awaited.commandName)… \(secondsLeft)s", systemImage: "hourglass")
                        .font(.headline)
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

/// The trainer's commands with this session's counts. Tapping a command counts a rep.
struct CommandTable: View {
    let commands: [TrainingCommand]
    let session: TrainingSessionModel

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(commands) { command in
                    let isAwaited = session.awaited?.commandName == command.name
                    Button {
                        session.markRep(for: command.name)
                    } label: {
                        HStack {
                            Text(command.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(session.count(for: command.name))").monospacedDigit().bold()
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(isAwaited ? Color.accentColor : .clear, in: .rect(cornerRadius: 8))
                        .foregroundStyle(isAwaited ? .white : .primary)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Counts one \(command.name)")
                }
            }
            .padding(4)
        }
        .frame(width: 130)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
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
