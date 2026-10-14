import Foundation

/// A command and the words the trainer says for it, as plain values the listener can use
/// off the main thread.
nonisolated struct SpokenCommand: Equatable, Sendable {
    let name: String
    /// Each entry is one way of saying the command, such as "sit" or "lie down".
    let words: [String]
}

/// Spots command words in a running speech transcript.
///
/// Speech recognition keeps re-sending the whole transcript as it grows (and sometimes revises
/// it), so this counts how many times each phrase has appeared and only reports a command when
/// its count goes up.
nonisolated struct CommandMatcher {
    let commands: [SpokenCommand]
    private var timesSeen: [String: Int] = [:]

    init(commands: [SpokenCommand]) {
        self.commands = commands
    }

    /// Looks at the latest transcript and returns the name of a command heard for the first
    /// time since the last call, or nil. If several are new, the one said last wins, so
    /// "no, down" reports Down.
    mutating func newCommand(in transcript: String) -> String? {
        newCommand(inAnyOf: [transcript])
    }

    /// Like `newCommand(in:)`, but checks every alternative guess the recognizer offers, so a
    /// command misheard in the top guess ("play") still counts if another guess has it ("lay").
    mutating func newCommand(inAnyOf transcripts: [String]) -> String? {
        let guesses = transcripts.map(Self.normalizedWords)
        var newest: (name: String, end: Int)?
        for command in commands {
            for phrase in command.words {
                let phraseWords = Self.normalizedWords(phrase)
                let key = phraseWords.joined(separator: " ")
                // The guess where this phrase appears most often; its last occurrence is the newest.
                let ends = guesses.map { Self.endIndices(of: phraseWords, in: $0) }.max { $0.count < $1.count } ?? []
                if ends.count > timesSeen[key, default: 0], let last = ends.last, last > (newest?.end ?? -1) {
                    newest = (command.name, last)
                }
                timesSeen[key] = max(timesSeen[key, default: 0], ends.count)
            }
        }
        return newest?.name
    }

    /// Forgets what was heard, for when a new transcript starts.
    mutating func reset() {
        timesSeen = [:]
    }

    /// Lowercase words with punctuation removed: "Down, buddy!" becomes ["down", "buddy"].
    static func normalizedWords(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
    }

    /// Where each whole-word occurrence of `phrase` ends in `words`.
    static func endIndices(of phrase: [String], in words: [String]) -> [Int] {
        guard !phrase.isEmpty, phrase.count <= words.count else { return [] }
        return (0...(words.count - phrase.count)).compactMap { start in
            Array(words[start..<(start + phrase.count)]) == phrase ? start + phrase.count - 1 : nil
        }
    }
}
