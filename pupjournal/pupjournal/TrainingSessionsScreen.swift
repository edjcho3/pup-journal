import SwiftData
import SwiftUI
import UIKit

/// A day picked in the calendar, to open the manual logging screen for.
struct LoggingDay: Identifiable, Hashable {
    let day: DateComponents
    var id: String { "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)" }
}

/// The training journal: a calendar with a dot on every day trained, and what the dog did on
/// the selected day. Any day up to today can be logged by hand.
struct TrainingSessionsScreen: View {
    @Query(sort: \RepRecord.date) private var records: [RepRecord]
    @Query(sort: \SessionRecording.date) private var recordings: [SessionRecording]
    @State private var selectedDay: DateComponents = TrainingHistory.dayKey(.now)
    @State private var loggingDay: LoggingDay?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TrainingCalendar(
                    trainedDays: TrainingHistory.trainedDays(in: records)
                        .union(TrainingHistory.recordedDays(in: recordings)),
                    selectedDay: $selectedDay)
                    .frame(height: 400)
                dayDetails
            }
            .padding()
        }
        .navigationTitle("Training sessions")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $loggingDay) { TrainingSessionScreen(day: $0.day) }
    }

    private var dayDetails: some View {
        let counts = TrainingHistory.counts(on: selectedDay, in: records)
        let dayRecordings = TrainingHistory.recordings(on: selectedDay, in: recordings)
        return VStack(alignment: .leading, spacing: 10) {
            Text(dayTitle).font(.title3.bold())
            if counts.isEmpty && dayRecordings.isEmpty {
                Text("No training logged on this day.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(counts, id: \.commandName) { count in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(count.commandName).font(.headline)
                            Spacer()
                            Text("\(count.total)").font(.headline.monospacedDigit())
                        }
                        Text(sourceText(count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                }
            }
            if !dayRecordings.isEmpty {
                Text("Recordings").font(.headline).padding(.top, 6)
                ForEach(dayRecordings) { recording in
                    NavigationLink {
                        FootageReviewScreen(source: .recording(assetID: recording.photosAssetID))
                    } label: {
                        HStack {
                            RecordingRow(recording: recording)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            Button {
                loggingDay = LoggingDay(day: selectedDay)
            } label: {
                Label(isToday ? "Log training for today" : "Log training for this day", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var isToday: Bool { selectedDay == TrainingHistory.dayKey(.now) }

    private var dayTitle: String {
        guard let date = Calendar.current.date(from: selectedDay) else { return "" }
        return isToday ? "Today" : date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    private func sourceText(_ count: DayCommandCount) -> String {
        RepSource.allCases.compactMap { source in
            count.bySource[source].map { "\($0) \(source.label)" }
        }
        .joined(separator: " · ")
    }
}

/// The iPhone's standard month calendar, with a dot under each day that has training.
struct TrainingCalendar: UIViewRepresentable {
    let trainedDays: Set<DateComponents>
    @Binding var selectedDay: DateComponents

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICalendarView {
        let calendarView = UICalendarView()
        calendarView.calendar = .current
        calendarView.tintColor = UIColor(named: "AccentColor")
        // Training can be logged for any past day, but not for the future.
        calendarView.availableDateRange = DateInterval(start: .distantPast, end: .now)
        calendarView.delegate = context.coordinator
        let selection = UICalendarSelectionSingleDate(delegate: context.coordinator)
        selection.selectedDate = selectedDay
        calendarView.selectionBehavior = selection
        context.coordinator.trainedDays = trainedDays
        return calendarView
    }

    func updateUIView(_ calendarView: UICalendarView, context: Context) {
        context.coordinator.parent = self
        let changedDays = context.coordinator.trainedDays.symmetricDifference(trainedDays)
        context.coordinator.trainedDays = trainedDays
        if !changedDays.isEmpty {
            calendarView.reloadDecorations(forDateComponents: Array(changedDays), animated: true)
        }
    }

    final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        var parent: TrainingCalendar
        var trainedDays: Set<DateComponents> = []

        init(_ parent: TrainingCalendar) {
            self.parent = parent
        }

        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents)
            -> UICalendarView.Decoration?
        {
            trainedDays.contains(TrainingHistory.dayKey(dateComponents))
                ? .default(color: UIColor(named: "AccentColor"), size: .large) : nil
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
            if let dateComponents { parent.selectedDay = TrainingHistory.dayKey(dateComponents) }
        }
    }
}
