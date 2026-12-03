import Foundation
import SwiftData

/// How a rep was counted.
enum RepSource: String, Codable, CaseIterable {
    /// The camera saw the dog do the command after it was heard (coming with sit/down detection).
    case camera
    /// Tapped + in the live camera during training.
    case tapped
    /// Logged by hand from the Training sessions calendar.
    case manual

    var label: String {
        switch self {
        case .camera: "seen by camera"
        case .tapped: "tapped in camera"
        case .manual: "logged by hand"
        }
    }
}

/// One saved rep of a command. Saved the moment it is counted, so nothing is lost if the app
/// closes mid-session.
@Model
final class RepRecord {
    /// Matches the in-session rep, so taking a rep back deletes exactly this record.
    @Attribute(.unique) var id: UUID
    var date: Date
    var commandName: String
    var sourceName: String

    init(id: UUID = UUID(), date: Date, commandName: String, source: RepSource) {
        self.id = id
        self.date = date
        self.commandName = commandName
        self.sourceName = source.rawValue
    }

    var source: RepSource { RepSource(rawValue: sourceName) ?? .manual }

    /// Saves a rep counted during training, and marks the heard command it answered as done.
    static func save(_ rep: LoggedRep, on date: Date, source: RepSource, in context: ModelContext) {
        context.insert(RepRecord(id: rep.id, date: date, commandName: rep.commandName, source: source))
        CommandAttempt.markDone(by: rep, in: context)
    }

    /// Deletes the saved copy of a rep that was taken back, and makes the heard command it
    /// answered not done again.
    static func delete(repID: UUID, in context: ModelContext) {
        CommandAttempt.undo(repID: repID, in: context)
        // Fetch and delete one by one: a batch delete would miss a rep inserted moments ago
        // that hasn't been written to storage yet. If the fetch ever fails, one extra rep
        // stays in the history; the session itself is fine.
        let matches = (try? context.fetch(FetchDescriptor<RepRecord>(predicate: #Predicate { $0.id == repID }))) ?? []
        for record in matches { context.delete(record) }
    }
}

/// One command's reps on one day.
struct DayCommandCount: Equatable {
    let commandName: String
    let total: Int
    let bySource: [RepSource: Int]
}

/// Groups saved reps by day for the calendar.
enum TrainingHistory {
    /// A calendar day as year, month and day only, so days compare equal however they were made.
    /// (Calendar's own components also set "is leap month", which would make equal days differ.)
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> DateComponents {
        dayKey(calendar.dateComponents([.year, .month, .day], from: date))
    }

    static func dayKey(_ components: DateComponents) -> DateComponents {
        DateComponents(year: components.year, month: components.month, day: components.day)
    }

    /// Every day with at least one rep.
    static func trainedDays(in records: [RepRecord], calendar: Calendar = .current) -> Set<DateComponents> {
        Set(records.map { dayKey($0.date, calendar: calendar) })
    }

    /// Each command practiced on `day`, in the order it was first practiced that day.
    static func counts(on day: DateComponents, in records: [RepRecord], calendar: Calendar = .current) -> [DayCommandCount] {
        let key = dayKey(day)
        let dayRecords = records.filter { dayKey($0.date, calendar: calendar) == key }.sorted { $0.date < $1.date }
        var order: [String] = []
        for record in dayRecords where !order.contains(record.commandName) { order.append(record.commandName) }
        return order.map { name in
            let reps = dayRecords.filter { $0.commandName == name }
            return DayCommandCount(
                commandName: name, total: reps.count,
                bySource: Dictionary(grouping: reps, by: \.source).mapValues(\.count))
        }
    }

    /// The time to save a hand-logged rep: now for today, midday for a past day.
    static func loggingDate(for day: DateComponents, now: Date = .now, calendar: Calendar = .current) -> Date {
        if dayKey(now, calendar: calendar) == dayKey(day) { return now }
        var midday = dayKey(day)
        midday.hour = 12
        return calendar.date(from: midday) ?? now
    }
}
