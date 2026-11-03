import Foundation

/// A command and the words the trainer says for it, as plain values the listener can use
/// off the main thread.
nonisolated struct SpokenCommand: Equatable, Sendable {
    let name: String
    /// Each entry is one way of saying the command, such as "sit" or "lie down".
    let words: [String]
}

/// Spots command words in what the speech recognizer hears.
///
/// The recognizer sends a quick first guess while a phrase is being said, then corrected
/// versions, so the same spoken command arrives several times. Only the phrase's start time is
/// reliable in a quick guess, so a command is identified by when its phrase began: the same
/// command again within `repeatWindowSeconds` is treated as the same spoken command.
nonisolated struct CommandSpotter {
    /// Words the recognizer often writes instead of a short command word. Applied for every
    /// command that uses the key word, so the trainer doesn't have to add them.
    static let commonMishearings: [String: [String]] = [
        "lay": ["layout"],
        "sit": ["set"],
    ]
    static let repeatWindowSeconds = 3.0

    let commands: [SpokenCommand]
    private var lastReported: [String: Double] = [:]

    init(commands: [SpokenCommand]) {
        self.commands = commands
    }

    /// The commands newly heard in a phrase that began at `phraseStart` (seconds since
    /// listening started), in the order they were said.
    mutating func newCommands(in phrase: String, phraseStart: Double) -> [String] {
        let words = Self.normalizedWords(phrase)
        var found: [(command: String, position: Int)] = []
        for command in commands {
            let positions = Self.phrases(for: command).flatMap { Self.startIndices(of: $0, in: words) }
            if let first = positions.min() { found.append((command.name, first)) }
        }
        var newCommands: [String] = []
        for match in found.sorted(by: { $0.position < $1.position }) {
            if let last = lastReported[match.command], abs(phraseStart - last) < Self.repeatWindowSeconds { continue }
            lastReported[match.command] = phraseStart
            newCommands.append(match.command)
        }
        return newCommands
    }

    /// Every way of saying a command: its words, plus common mishearings of each word.
    static func phrases(for command: SpokenCommand) -> [[String]] {
        var phrases: [[String]] = []
        for phrase in command.words.map(normalizedWords) where !phrase.isEmpty {
            phrases.append(phrase)
            for (index, word) in phrase.enumerated() {
                for mishearing in commonMishearings[word] ?? [] {
                    var variant = phrase
                    variant[index] = mishearing
                    phrases.append(variant)
                }
            }
        }
        return phrases
    }

    /// Lowercase words with punctuation removed: "Down, buddy!" becomes ["down", "buddy"].
    static func normalizedWords(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
    }

    /// Where each whole-word occurrence of `phrase` starts in `words`.
    static func startIndices(of phrase: [String], in words: [String]) -> [Int] {
        guard !phrase.isEmpty, phrase.count <= words.count else { return [] }
        return (0...(words.count - phrase.count)).filter { start in
            Array(words[start..<(start + phrase.count)]) == phrase
        }
    }
}
