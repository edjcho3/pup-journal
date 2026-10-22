import Foundation
import SwiftData
import Testing

@testable import pupjournal

@MainActor
struct TrainingHistoryTests {
    let calendar = Calendar(identifier: .gregorian)

    private func date(_ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }

    @Test func calendarMarksOnlyDaysWithReps() {
        let records = [
            RepRecord(date: date(14), commandName: "Sit", source: .tapped),
            RepRecord(date: date(14, hour: 18), commandName: "Down", source: .manual),
            RepRecord(date: date(16), commandName: "Sit", source: .tapped),
        ]
        let days = TrainingHistory.trainedDays(in: records, calendar: calendar)
        #expect(days == [DateComponents(year: 2026, month: 10, day: 14), DateComponents(year: 2026, month: 10, day: 16)])
    }

    @Test func dayShowsEachCommandWithHowItWasCounted() {
        let records = [
            RepRecord(date: date(14, hour: 10), commandName: "Down", source: .tapped),
            RepRecord(date: date(14, hour: 9), commandName: "Sit", source: .tapped),
            RepRecord(date: date(14, hour: 11), commandName: "Sit", source: .manual),
            RepRecord(date: date(15), commandName: "Sit", source: .manual),
        ]
        let counts = TrainingHistory.counts(on: DateComponents(year: 2026, month: 10, day: 14), in: records, calendar: calendar)
        #expect(counts.map(\.commandName) == ["Sit", "Down"])
        #expect(counts[0].total == 2)
        #expect(counts[0].bySource == [.tapped: 1, .manual: 1])
    }

    @Test func pastDayLogsAtMiddayAndTodayLogsNow() {
        let now = date(16, hour: 20)
        let past = TrainingHistory.loggingDate(for: DateComponents(year: 2026, month: 10, day: 12), now: now, calendar: calendar)
        #expect(past == date(12, hour: 12))
        let today = TrainingHistory.loggingDate(for: DateComponents(year: 2026, month: 10, day: 16), now: now, calendar: calendar)
        #expect(today == now)
    }

    @Test func savedRepsSurviveClosingAndReopeningTheApp() throws {
        let storeURL = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: storeURL) }
        let schema = Schema([TrainingCommand.self, RepRecord.self])

        let firstLaunch = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let session = TrainingSessionModel()
        RepRecord.save(session.markRep(for: "Sit"), on: date(16), source: .manual, in: firstLaunch.mainContext)
        RepRecord.save(session.markRep(for: "Sit"), on: date(16), source: .manual, in: firstLaunch.mainContext)
        try firstLaunch.mainContext.save()

        let secondLaunch = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let saved = try secondLaunch.mainContext.fetch(FetchDescriptor<RepRecord>())
        #expect(saved.count == 2)
        #expect(saved.allSatisfy { $0.commandName == "Sit" && $0.source == .manual })
    }

    @Test func takingARepBackDeletesItsSavedCopy() throws {
        let container = try ModelContainer(
            for: RepRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let session = TrainingSessionModel()
        RepRecord.save(session.markRep(for: "Sit"), on: date(16), source: .tapped, in: context)
        RepRecord.save(session.markRep(for: "Down"), on: date(16), source: .tapped, in: context)
        if let removed = session.removeLastRep(for: "Sit") { RepRecord.delete(repID: removed.id, in: context) }
        let saved = try context.fetch(FetchDescriptor<RepRecord>())
        #expect(saved.map(\.commandName) == ["Down"])
    }
}
