import Foundation
import SwiftData

/// What the camera can check the dog doing, so automatic mode can count a rep by itself.
enum DetectableAction: String, CaseIterable, Codable {
    case none, sit, down

    /// The position the camera looks for, if this command has one.
    var posture: DogPosture? {
        switch self {
        case .none: nil
        case .sit: .sitting
        case .down: .lyingDown
        }
    }

    var label: String {
        switch self {
        case .none: "Count by tapping"
        case .sit: "Sitting"
        case .down: "Lying down"
        }
    }
}

/// One command the trainer teaches, such as Sit. The list is editable because every
/// dog learns its own words.
@Model
final class TrainingCommand {
    var name: String
    /// Words the trainer says for this command, in lowercase, such as ["sit", "sitz"].
    var spokenWords: [String]
    var detectableActionName: String
    var sortOrder: Int

    init(name: String, spokenWords: [String], detectableAction: DetectableAction = .none, sortOrder: Int) {
        self.name = name
        self.spokenWords = spokenWords
        self.detectableActionName = detectableAction.rawValue
        self.sortOrder = sortOrder
    }

    var detectableAction: DetectableAction {
        get { DetectableAction(rawValue: detectableActionName) ?? .none }
        set { detectableActionName = newValue.rawValue }
    }

    /// Turns what the user typed, such as "Sit, sitz ", into clean spoken words: ["sit", "sitz"].
    static func spokenWords(from text: String) -> [String] {
        var words: [String] = []
        for part in text.split(separator: ",") {
            let word = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !word.isEmpty && !words.contains(word) { words.append(word) }
        }
        return words
    }

    /// The commands a new user starts with: the original prototype's, plus the ones Cosmo knows.
    static let starterCommands: [(name: String, words: [String], action: DetectableAction)] = [
        ("Sit", ["sit"], .sit),
        ("Down", ["down", "lay", "lie down", "lay down"], .down),
        ("Stay", ["stay"], .none),
        ("Come", ["come", "here"], .none),
        ("Shake", ["shake", "paw"], .none),
        ("Crate", ["crate"], .none),
        ("Drop", ["drop", "drop it"], .none),
        ("Heel", ["heel"], .none),
        ("Leave it", ["leave it"], .none),
        ("Touch", ["touch"], .none),
        ("Spin", ["spin"], .none),
        ("Place", ["place"], .none),
    ]

    /// The words in `words` that another command already uses, directly or as a common
    /// mishearing, each with that command's name. Saving them would make one spoken word
    /// count for two commands.
    static func conflicts(in words: [String], with otherCommands: [SpokenCommand]) -> [(word: String, usedBy: String)] {
        words.compactMap { word in
            let phrase = CommandSpotter.normalizedWords(word)
            guard let other = otherCommands.first(where: { CommandSpotter.phrases(for: $0).contains(phrase) }) else {
                return nil
            }
            return (word, other.name)
        }
    }

    /// The command's words, as a plain value the speech listener can use.
    var spokenCommand: SpokenCommand {
        SpokenCommand(name: name, words: spokenWords)
    }

    /// Adds the starter commands the first time the app runs.
    static func insertStarterCommandsIfEmpty(in context: ModelContext) throws {
        guard try context.fetchCount(FetchDescriptor<TrainingCommand>()) == 0 else { return }
        for (index, command) in starterCommands.enumerated() {
            context.insert(
                TrainingCommand(
                    name: command.name, spokenWords: command.words, detectableAction: command.action,
                    sortOrder: index))
        }
        try context.save()
    }
}
