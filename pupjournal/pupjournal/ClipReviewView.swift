import AVFoundation
import AVKit
import Observation
import SwiftUI

/// Publishes the player's current time so views that depend on it redraw as the video plays.
@Observable
final class PlaybackClock {
    private(set) var seconds = 0.0
    private var player: AVPlayer?
    private var observer: Any?

    func start(_ player: AVPlayer) {
        stop()
        self.player = player
        let interval = CMTime(value: 1, timescale: 30)
        observer = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.seconds = time.seconds }
        }
    }

    func stop() {
        if let observer { player?.removeTimeObserver(observer) }
        observer = nil
        player = nil
    }
}

/// Plays an analyzed clip with the dog skeleton drawn over it, and lets the user pick one dog to follow.
struct ClipReviewView: View {
    let analysis: ClipAnalysis
    let player: AVPlayer
    @State private var clock = PlaybackClock()
    /// The chosen dog in every frame, once the user has tapped one.
    @State private var trackedDog: [TrackedDog]?
    @State private var isChoosingDog = false
    @State private var tapHint: String?
    /// The steady posture in each frame, for the chosen dog (or the main dog until one is chosen).
    @State private var postures: [DogPosture?] = []

    private var frameIndex: Int? { analysis.frameIndex(at: clock.seconds) }

    var body: some View {
        VStack(spacing: 12) {
            VideoPlayer(player: player)
                .overlay { skeletonLayer }
                .overlay(alignment: .top) { banner }
                .clipShape(.rect(cornerRadius: 12))

            Text(postureText)
                .font(.headline)
            Text(summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            BodyPartLegend()
            chooseDogButton
        }
        .padding()
        .onAppear {
            clock.start(player)
            player.play()
        }
        .onDisappear {
            player.pause()
            clock.stop()
        }
        .task {
            // Worked out once here (and again when a dog is chosen), not on every redraw.
            postures = analysis.steadyPostures(of: analysis.mainDogs)
        }
    }

    private var postureText: String {
        guard let frameIndex, frameIndex < postures.count, let posture = postures[frameIndex] else {
            return "Position: can't tell from this angle"
        }
        return "Position: \(posture.label)"
    }

    // MARK: - Skeleton

    @ViewBuilder private var skeletonLayer: some View {
        let frame = frameIndex.map { analysis.frames[$0] }
        if isChoosingDog {
            // Every dog is shown while choosing, and taps go to the skeleton layer, not the player.
            GeometryReader { geometry in
                ZStack {
                    SkeletonOverlay(dogs: frame?.dogs ?? [], videoSize: analysis.videoSize)
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { location in chooseDog(at: location, in: geometry.size) }
                }
            }
        } else if let trackedDog, let frameIndex {
            switch trackedDog[frameIndex] {
            case .found(let pose):
                SkeletonOverlay(dogs: [pose], videoSize: analysis.videoSize)
            case .holding(let pose):
                SkeletonOverlay(dogs: [pose], videoSize: analysis.videoSize).opacity(0.4)
            case .lost:
                EmptyView()
            }
        } else {
            SkeletonOverlay(dogs: frame?.dogs ?? [], videoSize: analysis.videoSize)
        }
    }

    @ViewBuilder private var banner: some View {
        if isChoosingDog {
            BannerLabel(text: tapHint ?? "Tap your dog", systemImage: "hand.tap")
        } else if let trackedDog, let frameIndex, case .lost = trackedDog[frameIndex] {
            BannerLabel(text: "Can't see enough of your dog here", systemImage: "eye.slash")
        }
    }

    // MARK: - Choosing a dog

    private var summary: String {
        guard let trackedDog else {
            return "Dog found in \(analysis.framesWithDog) of \(analysis.frames.count) frames"
        }
        let found = trackedDog.count { if case .found = $0 { true } else { false } }
        return "Following your dog: found in \(found) of \(trackedDog.count) frames"
    }

    @ViewBuilder private var chooseDogButton: some View {
        if isChoosingDog {
            Button("Cancel") {
                isChoosingDog = false
                tapHint = nil
            }
        } else {
            Button(trackedDog == nil ? "Choose my dog" : "Choose a different dog", systemImage: "pawprint") {
                player.pause()
                tapHint = nil
                isChoosingDog = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func chooseDog(at location: CGPoint, in size: CGSize) {
        guard let frameIndex else { return }
        let videoRect = AVMakeRect(aspectRatio: analysis.videoSize, insideRect: CGRect(origin: .zero, size: size))
        let tap = SkeletonOverlay.videoPoint(location, in: videoRect)
        guard let dogIndex = DogTracker.dogIndex(nearestTo: tap, in: analysis.frames[frameIndex]) else {
            tapHint = analysis.frames[frameIndex].dogs.isEmpty
                ? "No dog found at this moment. Cancel, move the video, and try again."
                : "Tap on one of the skeletons"
            return
        }
        let followed = DogTracker.follow(dogIndex, from: frameIndex, in: analysis.frames)
        trackedDog = followed
        postures = analysis.steadyPostures(of: followed.map(\.pose))
        isChoosingDog = false
        tapHint = nil
        player.play()
    }
}

/// A short message shown at the top of the video.
struct BannerLabel: View {
    let text: String
    let systemImage: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: .capsule)
            .padding(.top, 12)
            .allowsHitTesting(false)
    }
}

/// Draws the skeletons of the given dogs, lined up with the video picture.
struct SkeletonOverlay: View {
    let dogs: [DogPose]
    let videoSize: CGSize
    /// True when the picture fills the whole box and its edges are cropped off (the live
    /// camera); false when the whole picture fits inside the box (clip review).
    var pictureFillsBox = false

    var body: some View {
        Canvas { context, size in
            let box = CGRect(origin: .zero, size: size)
            let videoRect = pictureFillsBox ? Self.fillRect(for: videoSize, in: box) : AVMakeRect(aspectRatio: videoSize, insideRect: box)
            for dog in dogs {
                draw(dog, in: videoRect, on: &context)
            }
        }
        .allowsHitTesting(false)  // let taps reach the player's controls
    }

    /// Where a picture of `videoSize` lands when scaled to cover all of `box`, centered, with
    /// whatever sticks out past the box cropped off. Matches the camera's aspect-fill preview.
    static func fillRect(for videoSize: CGSize, in box: CGRect) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0 else { return box }
        let scale = max(box.width / videoSize.width, box.height / videoSize.height)
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Where a point Vision found lands on screen once the picture is drawn in `videoRect`.
    /// Vision puts (0, 0) at the bottom left; the screen puts it at the top left.
    static func screenPoint(_ point: CGPoint, in videoRect: CGRect) -> CGPoint {
        CGPoint(x: videoRect.minX + point.x * videoRect.width, y: videoRect.minY + (1 - point.y) * videoRect.height)
    }

    /// The point Vision would report for a spot on screen (0 to 1 across the picture, origin at
    /// the bottom left): the reverse of `screenPoint`.
    static func videoPoint(_ point: CGPoint, in videoRect: CGRect) -> CGPoint {
        CGPoint(x: (point.x - videoRect.minX) / videoRect.width, y: 1 - (point.y - videoRect.minY) / videoRect.height)
    }

    /// The share (0...1) of the points found on `dog` that land outside `box`, when a picture of
    /// `videoSize` fills the box with its edges cropped. 0 when no points were found.
    static func shareOffScreen(of dog: DogPose, videoSize: CGSize, box: CGRect) -> Double {
        guard !dog.joints.isEmpty else { return 0 }
        let videoRect = fillRect(for: videoSize, in: box)
        let offScreen = dog.joints.values.count { !box.contains(screenPoint($0, in: videoRect)) }
        return Double(offScreen) / Double(dog.joints.count)
    }

    private func draw(_ dog: DogPose, in videoRect: CGRect, on context: inout GraphicsContext) {
        func screenPoint(_ joint: DogJoint) -> CGPoint? {
            dog.joints[joint].map { Self.screenPoint($0, in: videoRect) }
        }
        var lines = Path()
        for (from, to) in DogJoint.skeletonLines {
            guard let start = screenPoint(from), let end = screenPoint(to) else { continue }
            lines.move(to: start)
            lines.addLine(to: end)
        }
        context.stroke(lines, with: .color(.white.opacity(0.8)), lineWidth: 2)
        for joint in DogJoint.allCases {
            guard let part = joint.bodyPart, let center = screenPoint(joint) else { continue }
            let dot = CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
            context.fill(Path(ellipseIn: dot), with: .color(part.color))
        }
    }
}

/// Explains which color is which body part.
struct BodyPartLegend: View {
    var body: some View {
        HStack(spacing: 12) {
            ForEach(BodyPart.allCases, id: \.self) { part in
                HStack(spacing: 4) {
                    Circle().fill(part.color).frame(width: 10, height: 10)
                    Text(part.name)
                }
            }
        }
        .font(.caption)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}
