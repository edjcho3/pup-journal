import CoreGraphics
import Foundation

/// A position Edward can mark while recording a training clip, to teach the position reader.
nonisolated enum TaughtPosition: String, CaseIterable, Codable, Sendable {
    case sitting, lyingDown, lyingOnSide, standing, tugCrouch, hindLegs

    var label: String {
        switch self {
        case .sitting: "Sitting"
        case .lyingDown: "Lying down"
        case .lyingOnSide: "On side"
        case .standing: "Standing"
        case .tugCrouch: "Tug crouch"
        case .hindLegs: "Hind legs"
        }
    }
}

/// One tap on a label button while recording: a position (nil for Unclear) or an activity
/// switched on or off. Undo marks the latest tap as undone instead of removing it, so the
/// saved clip shows what happened.
nonisolated struct TeachingTap: Codable, Equatable, Sendable {
    enum Kind: Codable, Equatable, Sendable {
        case position(TaughtPosition?)
        case activity(String)
    }

    let time: Double
    let kind: Kind
    var isUndone = false
}

/// The labels tapped while recording a training clip, and what they mean for each moment.
/// A position holds from its tap until the next one. Activities (walking, chewing, commands)
/// switch on and off on their own, so several can be on alongside a position.
nonisolated struct TeachingLabels: Codable, Equatable, Sendable {
    /// Frames this close to a position change aren't labeled: Edward taps a moment after
    /// Cosmo moves, and he is between positions anyway.
    static let secondsSkippedAroundChange = 0.5

    private(set) var taps: [TeachingTap] = []

    /// The position lit now, or nil for Unclear.
    var currentPosition: TaughtPosition? { position(at: .infinity) }
    var activeActivities: Set<String> { activities(at: .infinity) }

    mutating func tapPosition(_ position: TaughtPosition?, at time: Double) {
        taps.append(TeachingTap(time: time, kind: .position(position)))
    }

    mutating func toggleActivity(_ activity: String, at time: Double) {
        taps.append(TeachingTap(time: time, kind: .activity(activity)))
    }

    /// Takes back the latest tap and says what it was, or nil when there's nothing to undo. An
    /// undone position makes the time since that tap Unclear (Cosmo had already moved, so the
    /// position before it is wrong too); an undone activity switch is as if it never happened.
    @discardableResult
    mutating func undo() -> String? {
        guard let index = taps.lastIndex(where: { !$0.isUndone }) else { return nil }
        taps[index].isUndone = true
        switch taps[index].kind {
        case .position(let position): return position?.label ?? "Unclear"
        case .activity(let activity): return activity
        }
    }

    var canUndo: Bool { taps.contains { !$0.isUndone } }

    /// The position at `time`, or nil when it was Unclear (or undone).
    func position(at time: Double) -> TaughtPosition? {
        var position: TaughtPosition?
        for tap in taps where tap.time <= time {
            if case .position(let tapped) = tap.kind { position = tap.isUndone ? nil : tapped }
        }
        return position
    }

    /// The position to train on at `time`: like `position(at:)`, but nil close to a change.
    func trainingPosition(at time: Double) -> TaughtPosition? {
        let nearChange = taps.contains { tap in
            if case .position = tap.kind { return abs(tap.time - time) < Self.secondsSkippedAroundChange }
            return false
        }
        return nearChange ? nil : position(at: time)
    }

    func activities(at time: Double) -> Set<String> {
        var active: Set<String> = []
        for tap in taps where tap.time <= time && !tap.isUndone {
            if case .activity(let activity) = tap.kind {
                if active.contains(activity) { active.remove(activity) } else { active.insert(activity) }
            }
        }
        return active
    }

    /// How many seconds each label was on over a clip of `duration` seconds, longest first,
    /// such as [("Sitting", 42), ("Chewing", 25)]. Labels on for equally long keep the order
    /// they first came on, position before activities. Unclear time isn't listed.
    func secondsPerLabel(duration: Double) -> [(label: String, seconds: Double)] {
        // Every moment a label can change, then the label held until the next one.
        let changes = ([0] + taps.map(\.time).filter { $0 < duration }).sorted()
        var seconds: [(label: String, seconds: Double)] = []
        func add(_ time: Double, to label: String) {
            if let index = seconds.firstIndex(where: { $0.label == label }) {
                seconds[index].seconds += time
            } else {
                seconds.append((label, time))
            }
        }
        for (index, start) in changes.enumerated() {
            let end = index + 1 < changes.count ? changes[index + 1] : duration
            guard end > start else { continue }
            if let position = position(at: start) { add(end - start, to: position.label) }
            for activity in activities(at: start).sorted() { add(end - start, to: activity) }
        }
        return seconds.enumerated()
            .sorted { ($1.element.seconds, $0.offset) < ($0.element.seconds, $1.offset) }
            .map(\.element)
    }

    /// "Sitting 42 s · Chewing 25 s", or "Nothing labeled".
    func summary(duration: Double) -> String {
        let parts = secondsPerLabel(duration: duration).map { "\($0.label) \(Int($0.seconds.rounded())) s" }
        return parts.isEmpty ? "Nothing labeled" : parts.joined(separator: " · ")
    }
}

/// One moment of a training clip: what the camera saw and the labels on at the time.
nonisolated struct TrainingClipSample: Codable, Equatable, Sendable {
    /// Seconds since recording started.
    let time: Double
    /// How far the phone pointed below level, in degrees, when the sensors were available.
    let tiltDown: Double?
    /// The camera frame's height divided by its width.
    let aspectRatio: Double
    /// The dog's joints (Vision's coordinates, 0 to 1, origin bottom left), by joint name, or
    /// nil when no dog was found.
    let joints: [String: [Double]]?
    /// The file name of a small picture of the dog saved at this moment, if one was.
    var picture: String?
    /// Filled in when the clip is saved, from the taps.
    var position: TaughtPosition?
    var activities: [String] = []

    init(time: Double, tiltDown: Double?, aspectRatio: Double, dog: DogPose?, picture: String? = nil) {
        self.time = time
        self.tiltDown = tiltDown
        self.aspectRatio = aspectRatio
        self.joints = dog.map { pose in
            Dictionary(uniqueKeysWithValues: pose.joints.map { ("\($0.key)", [Double($0.value.x), Double($0.value.y)]) })
        }
        self.picture = picture
    }

    /// The dog's skeleton, rebuilt from the saved joints.
    var dog: DogPose? {
        joints.map { saved in
            DogPose(joints: Dictionary(uniqueKeysWithValues: DogJoint.allCases.compactMap { joint in
                saved["\(joint)"].map { (joint, CGPoint(x: $0[0], y: $0[1])) }
            }))
        }
    }
}

/// A recording made to teach the app, saved as a folder: clip.json plus the small pictures.
nonisolated struct TrainingClip: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let duration: Double
    let labels: TeachingLabels
    let samples: [TrainingClipSample]

    var summary: String { labels.summary(duration: duration) }
}

/// Where training clips are kept on the phone, one folder each, and how they're sent to the Mac.
nonisolated enum TrainingClipStore {
    static var folder: URL {
        URL.documentsDirectory.appending(path: "TrainingClips", directoryHint: .isDirectory)
    }

    static func folder(for id: UUID) -> URL {
        folder.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    /// Writes the clip's labels and samples next to its pictures.
    static func save(_ clip: TrainingClip) throws {
        let clipFolder = folder(for: clip.id)
        try FileManager.default.createDirectory(at: clipFolder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(clip).write(to: clipFolder.appending(path: "clip.json"), options: .atomic)
    }

    /// Every saved clip, newest first. Folders without a readable clip.json (a recording that
    /// was never saved) are skipped.
    static func all() -> [TrainingClip] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return folders.compactMap { clipFolder in
            (try? Data(contentsOf: clipFolder.appending(path: "clip.json")))
                .flatMap { try? decoder.decode(TrainingClip.self, from: $0) }
        }
        .sorted { $0.date > $1.date }
    }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    /// Every saved clip in one zip file, ready to AirDrop to the Mac.
    static func zipForSending() throws -> URL {
        let zipped = URL.temporaryDirectory.appending(path: "Pup Journal training clips.zip")
        try? FileManager.default.removeItem(at: zipped)
        var coordinatorError: NSError?
        var copyError: (any Error)?
        // Reading a folder "for uploading" makes the system zip it.
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinatorError) { zip in
            do { try FileManager.default.copyItem(at: zip, to: zipped) } catch { copyError = error }
        }
        if let error = coordinatorError ?? copyError { throw error }
        return zipped
    }
}
