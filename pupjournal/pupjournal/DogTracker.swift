import CoreGraphics

/// What the app knows about the chosen dog in one frame.
nonisolated enum TrackedDog: Sendable {
    /// Found in this frame.
    case found(DogPose)
    /// Missed in this frame, so its last known pose is shown briefly instead.
    case holding(DogPose)
    /// Not found for a while; the app says it lost the dog rather than guess.
    case lost

    var pose: DogPose? {
        switch self {
        case .found(let pose), .holding(let pose): pose
        case .lost: nil
        }
    }
}

/// Follows one chosen dog through a clip, ignoring any other dog.
///
/// Vision finds every dog in each frame but can't say which is which, so each frame the
/// tracker takes the dog that is closest to where the chosen dog just was and whose coat
/// looks the same. If no dog fits, it holds the last pose briefly, then reports the dog lost.
nonisolated enum DogTracker {
    /// How many missed frames to keep showing the last pose (0.3 s at 10 frames a second).
    static let framesToHold = 3
    /// Coats further apart than this belong to different dogs.
    static let maximumCoatDistance = 0.09
    /// How far (as a fraction of the picture) the dog may move between frames, at least.
    static let minimumJump = 0.08
    /// How much further the dog may have moved for each frame it was missed.
    static let extraJumpPerMissedFrame = 0.05
    /// The furthest the tracker looks for the dog, however long it has been missing.
    static let maximumJump = 0.2

    /// Picks the dog nearest a tap, or nil if no dog is close to it.
    static func dogIndex(nearestTo tap: CGPoint, in frame: PoseFrame) -> Int? {
        let distances = frame.dogs.enumerated().compactMap { index, dog -> (Int, Double)? in
            guard let bounds = dog.bounds else { return nil }
            let dx = max(bounds.minX - tap.x, 0, tap.x - bounds.maxX)
            let dy = max(bounds.minY - tap.y, 0, tap.y - bounds.maxY)
            return (index, (dx * dx + dy * dy).squareRoot())
        }
        guard let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 <= 0.1 else { return nil }
        return nearest.0
    }

    /// Follows the dog at `dogIndex` in frame `startIndex`, forward and backward through the clip.
    static func follow(_ dogIndex: Int, from startIndex: Int, in frames: [PoseFrame]) -> [TrackedDog] {
        let chosen = frames[startIndex].dogs[dogIndex]
        let forward = follow(chosen, through: frames[(startIndex + 1)...])
        let backward = follow(chosen, through: frames[..<startIndex].reversed())
        return backward.reversed() + [.found(chosen)] + forward
    }

    private static func follow(_ chosen: DogPose, through frames: some Sequence<PoseFrame>) -> [TrackedDog] {
        var last = chosen
        var missedFrames = 0
        var result: [TrackedDog] = []
        for frame in frames {
            // Coats are compared with the dog as it looked when chosen, so the remembered
            // color can't drift toward another dog's.
            if let match = bestMatch(in: frame.dogs, for: last, coat: chosen.coatColor, missedFrames: missedFrames) {
                result.append(.found(match))
                last = match
                missedFrames = 0
            } else {
                missedFrames += 1
                result.append(missedFrames <= framesToHold ? .holding(last) : .lost)
            }
        }
        return result
    }

    private static func bestMatch(
        in dogs: [DogPose], for last: DogPose, coat: CoatColor?, missedFrames: Int
    ) -> DogPose? {
        guard let lastCenter = last.center else { return nil }
        let size = last.bounds.map { ($0.width * $0.width + $0.height * $0.height).squareRoot() } ?? 0
        // The longer the dog has been missing, the further it may have moved.
        let allowedJump = min(
            maximumJump, max(minimumJump, 0.5 * size) + extraJumpPerMissedFrame * Double(missedFrames))
        let candidates = dogs.compactMap { dog -> (DogPose, Double)? in
            guard let center = dog.center else { return nil }
            let jump = ((center.x - lastCenter.x) * (center.x - lastCenter.x)
                + (center.y - lastCenter.y) * (center.y - lastCenter.y)).squareRoot()
            switch (coat, dog.coatColor) {
            case (let chosenCoat?, let dogCoat?):
                guard chosenCoat.distance(to: dogCoat) <= maximumCoatDistance else { return nil }
            case (.some, nil):
                // No coat to compare, so only trust a dog right where the chosen one just was.
                guard missedFrames == 0, jump <= minimumJump else { return nil }
            case (nil, _):
                break
            }
            return jump <= allowedJump ? (dog, jump) : nil
        }
        return candidates.min(by: { $0.1 < $1.1 })?.0
    }
}
