import CoreGraphics
import Foundation

/// How lively the dog is right now, from how much it has moved in the last second.
nonisolated enum EnergyLevel: Sendable, Equatable {
    case calm, active, veryActive

    /// Movement below this is calm: lying, standing still, a pause while walking, a head turn
    /// or a tail wag. From Edward's clips (2026-12-03), still read 0.1–0.4 and a fast head
    /// turn, lying down to sitting, or a tail wag 0.5–0.7. Raised from 0.5 on 2026-12-04, when
    /// Edward saw a slow walk with a little wagging read Very active live.
    static let activeFrom = 0.7
    /// Walking read 0.7–3.4 on the clips, and a jump 1.4.
    static let veryActiveFrom = 1.3

    init(movement: Double) {
        self = movement >= Self.veryActiveFrom ? .veryActive : movement >= Self.activeFrom ? .active : .calm
    }

    var label: String {
        switch self {
        case .calm: "Calm"
        case .active: "Active"
        case .veryActive: "Very active"
        }
    }

    var systemImage: String {
        switch self {
        case .calm: "leaf"
        case .active: "figure.walk"
        case .veryActive: "bolt.fill"
        }
    }
}

/// Movement measured from the skeleton: how much it changes shape, so the camera panning or
/// zooming, or the dog being near or far, doesn't count, only its legs, head and tail moving.
nonisolated enum DogMovement {
    /// Fewer joints than this is too little of a skeleton to measure.
    static let minimumJoints = 5

    /// The joints found, in the video's pixels so a tall portrait picture doesn't stretch them.
    static func joints(of pose: DogPose, videoSize: CGSize) -> [DogJoint: CGPoint]? {
        guard pose.joints.count >= minimumJoints else { return nil }
        return pose.joints.mapValues { CGPoint(x: $0.x * videoSize.width, y: $0.y * videoSize.height) }
    }

    /// How far the joints found in both skeletons moved, on average, in skeleton sizes. The
    /// middle and size come only from those shared joints: Vision often misses a few joints for
    /// a frame, and measuring with them made the middle jump, which read as movement while
    /// Cosmo stood still (IMG_2307 at 0:12 and 0:15).
    static func change(from earlier: [DogJoint: CGPoint], to later: [DogJoint: CGPoint]) -> Double? {
        let shared = Set(earlier.keys).intersection(later.keys)
        guard shared.count >= minimumJoints - 1 else { return nil }
        let before = shape(of: earlier.filter { shared.contains($0.key) })
        let after = shape(of: later.filter { shared.contains($0.key) })
        let total = shared.reduce(0.0) { sum, joint in
            sum + hypot(after[joint]!.x - before[joint]!.x, after[joint]!.y - before[joint]!.y)
        }
        return total / Double(shared.count)
    }

    /// Each joint's place relative to the middle of these joints, in units of their size.
    private static func shape(of points: [DogJoint: CGPoint]) -> [DogJoint: CGPoint] {
        let xs = points.values.map(\.x), ys = points.values.map(\.y)
        let middle = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
        let size = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!, 1)
        return points.mapValues { CGPoint(x: ($0.x - middle.x) / size, y: ($0.y - middle.y) / size) }
    }
}

/// Reads the dog's energy live from skeletons as they arrive: the average movement over the
/// last second.
nonisolated struct EnergyMeter {
    /// Skeletons are compared a tenth of a second apart, the rate the levels were measured at on
    /// Edward's clips. Comparing more often would add up more of Vision's small jitter.
    static let secondsBetweenSamples = 0.1
    static let secondsAveraged = 1.0
    /// Fewer measurements than this in the last second is too little to tell.
    static let minimumChanges = 3

    private var lastSample: (time: TimeInterval, joints: [DogJoint: CGPoint])?
    private var changes: [(time: TimeInterval, movement: Double)] = []

    /// Adds the dog's skeleton seen at `time` (nil when no dog was found), and returns the
    /// energy over the last second, or nil when the dog was seen too little to tell.
    @discardableResult
    mutating func add(_ pose: DogPose?, videoSize: CGSize, at time: TimeInterval) -> EnergyLevel? {
        changes.removeAll { time - $0.time > Self.secondsAveraged }
        guard let joints = pose.flatMap({ DogMovement.joints(of: $0, videoSize: videoSize) }) else {
            lastSample = nil
            return level
        }
        if let last = lastSample {
            let elapsed = time - last.time
            guard elapsed >= Self.secondsBetweenSamples else { return level }
            if let change = DogMovement.change(from: last.joints, to: joints) {
                changes.append((time, change / elapsed))
            }
        }
        lastSample = (time, joints)
        return level
    }

    private var level: EnergyLevel? {
        guard changes.count >= Self.minimumChanges else { return nil }
        return EnergyLevel(movement: changes.reduce(0) { $0 + $1.movement } / Double(changes.count))
    }
}
