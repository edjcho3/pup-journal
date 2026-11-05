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
/// The recognizer sends quick guesses while a phrase is being said, then finalizes stretches of
/// speech, and the next quick guess covers only what came after. So the number of times a
/// command has been said is (times in finalized text) + (times in the current quick guess).
/// Each time that total goes up, the command was said again; corrections of the same words
/// don't raise it, so they aren't counted twice. When a stretch is finalized, the count is
/// re-synced to it, so a word a quick guess heard but the final version dropped can't hide the
/// next real command.
nonisolated struct CommandSpotter {
    /// Words the recognizer often writes instead of a short command word. Applied for every
    /// command that uses the key word, so the trainer doesn't have to add them.
    static let commonMishearings: [String: [String]] = [
        "lay": ["layout"],
        "sit": ["set"],
    ]

    let commands: [SpokenCommand]
    private var finalizedCounts: [String: Int] = [:]
    private var reportedCounts: [String: Int] = [:]
    /// Where each command appeared in the latest quick guess.
    private var quickGuessPositions: [String: [Int]] = [:]

    init(commands: [SpokenCommand]) {
        self.commands = commands
    }

    /// The commands newly said in this result, once per new time said, in the order said.
    /// `isFinal` is true when the recognizer has finalized this stretch of speech.
    mutating func newCommands(in text: String, isFinal: Bool) -> [String] {
        let words = Self.normalizedWords(text)
        var newlySaid: [(command: String, position: Int)] = []
        for command in commands {
            let positions = Self.occurrences(of: command, in: words)
            let total = finalizedCounts[command.name, default: 0] + positions.count
            let reported = reportedCounts[command.name, default: 0]
            if total > reported {
                // The newest occurrences are the ones not reported yet.
                newlySaid += positions.suffix(total - reported).map { (command.name, $0) }
                reportedCounts[command.name] = total
            }
            if isFinal {
                finalizedCounts[command.name, default: 0] += positions.count
                // Commands the quick guess heard after this finalized stretch are still pending.
                let stillPending = quickGuessPositions[command.name, default: []].count { $0 >= words.count }
                reportedCounts[command.name] = finalizedCounts[command.name, default: 0] + stillPending
            } else {
                quickGuessPositions[command.name] = positions
            }
        }
        if isFinal { quickGuessPositions = [:] }
        return newlySaid.sorted { $0.position < $1.position }.map(\.command)
    }

    /// Where each separate occurrence of a command starts, counting overlapping ways of saying
    /// it once ("lay down" is one Down, not "lay" plus "down").
    static func occurrences(of command: SpokenCommand, in words: [String]) -> [Int] {
        let matches = phrases(for: command)
            .flatMap { phrase in startIndices(of: phrase, in: words).map { (start: $0, end: $0 + phrase.count) } }
            .sorted { ($0.start, -$0.end) < ($1.start, -$1.end) }
        var starts: [Int] = []
        var coveredUntil = 0
        for match in matches where match.start >= coveredUntil {
            starts.append(match.start)
            coveredUntil = match.end
        }
        return starts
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
