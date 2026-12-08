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

/// Follows the chosen dog in the live camera, one frame at a time.
///
/// Mainly by position: the dog nearest where the chosen one just was. A dog's coat color reads
/// quite differently from frame to frame as it turns (Cosmo's sweater, fur and the floor behind
/// him get mixed in; IMG_2281 read 0.01–0.22 apart for Cosmo alone), so coat color only decides
/// between dogs that are both close, and finds the dog when it jumps across the picture (a
/// handheld phone panning) or comes back into view: if exactly one dog in view looks like it.
nonisolated struct LiveDogTracker {
    /// How long a missed dog keeps its last skeleton (faded) before it counts as lost. Vision
    /// often misses a dog for a few frames, even when it is in plain view.
    static let framesToHold = 15  // 1 s at the camera's ~15 analyzed frames a second
    /// Pieces of skeleton smaller than this are Vision splitting a dog, not a dog.
    static let minimumJoints = 4
    /// How far (as a fraction of the picture) the dog may move between frames, at least, or a
    /// third of its size if that is more.
    static let minimumJump = 0.08
    /// How much further it may have moved for each frame it was missed, up to `maximumJump`.
    static let extraJumpPerMissedFrame = 0.02
    static let maximumJump = 0.3
    /// A lone dog nearby whose coat is further than this from the chosen dog's is another dog
    /// that walked into its place. Cosmo himself read up to about 0.15 from his usual coat.
    static let maximumCoatDistanceNearby = 0.17
    /// Two nearby dogs whose coats are closer than this to each other can't be told apart by
    /// color, so the one nearest the chosen dog's last place wins.
    static let coatDifferenceThatCounts = 0.05
    /// The chosen dog's coat is averaged over this many sightings, since one frame is noisy.
    static let sightingsForCoat = 10

    /// True when the dog was lost and two dogs in view look like it (or its coat was never
    /// read), so the user must choose it again.
    private(set) var cantTellWhichDog = false
    private var last: DogPose
    private var missedFrames = 0
    private var coatSightings: [CoatColor] = []

    init(chosen: DogPose) {
        last = chosen
        if let coat = chosen.coatColor { coatSightings = [coat] }
    }

    /// The chosen dog's usual coat color, or nil if it was never read.
    var coat: CoatColor? {
        guard !coatSightings.isEmpty else { return nil }
        let count = Double(coatSightings.count)
        return CoatColor(
            red: coatSightings.map(\.red).reduce(0, +) / count,
            green: coatSightings.map(\.green).reduce(0, +) / count,
            blue: coatSightings.map(\.blue).reduce(0, +) / count)
    }

    /// Finds the chosen dog among the dogs in the newest frame.
    mutating func update(with dogs: [DogPose]) -> TrackedDog {
        let dogs = dogs.filter { $0.joints.count >= Self.minimumJoints && $0.center != nil }
        if missedFrames <= Self.framesToHold, let match = nearbyMatch(in: dogs) {
            return found(match)
        }
        let lookAlikes = coat.map { coat in
            dogs.filter { $0.coatColor.map { coat.distance(to: $0) <= Self.maximumCoatDistanceNearby } ?? false }
        }
        if let lookAlikes, lookAlikes.count == 1 { return found(lookAlikes[0]) }
        missedFrames += 1
        if missedFrames <= Self.framesToHold { return .holding(last) }
        cantTellWhichDog = !dogs.isEmpty && (lookAlikes?.count ?? 2) > 1
        return .lost
    }

    /// The dog close to where the chosen one just was; if several are, the one whose coat looks
    /// most like it, unless their coats look alike, and then the nearest.
    private func nearbyMatch(in dogs: [DogPose]) -> DogPose? {
        guard let lastCenter = last.center else { return nil }
        let size = last.bounds.map { max($0.width, $0.height) } ?? 0
        let allowedJump = min(
            Self.maximumJump, max(Self.minimumJump, size / 3) + Self.extraJumpPerMissedFrame * Double(missedFrames))
        let nearby = dogs.map { dog in (dog: dog, jump: Self.distance(dog.center!, lastCenter)) }
            .filter { $0.jump <= allowedJump }
            .sorted { $0.jump < $1.jump }
        guard let nearest = nearby.first else { return nil }
        guard let coat else { return nearest.dog }
        if nearby.count == 1 {
            let distance = nearest.dog.coatColor.map { coat.distance(to: $0) } ?? 0
            return distance <= Self.maximumCoatDistanceNearby ? nearest.dog : nil
        }
        let byCoat = nearby.compactMap { candidate in
            candidate.dog.coatColor.map { (dog: candidate.dog, distance: coat.distance(to: $0)) }
        }.sorted { $0.distance < $1.distance }
        guard byCoat.count > 1, byCoat[1].distance - byCoat[0].distance >= Self.coatDifferenceThatCounts else {
            return nearest.dog
        }
        return byCoat[0].dog
    }

    private mutating func found(_ dog: DogPose) -> TrackedDog {
        last = dog
        missedFrames = 0
        cantTellWhichDog = false
        if coatSightings.count < Self.sightingsForCoat, let coatColor = dog.coatColor {
            coatSightings.append(coatColor)
        }
        return .found(dog)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }
}
