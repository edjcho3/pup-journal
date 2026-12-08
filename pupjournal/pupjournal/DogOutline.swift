import SwiftUI

/// Keeps the box around the dog steady: Vision's joints wobble a little from frame to frame,
/// and a box drawn straight from them shakes. Each new box moves the outline only part of the
/// way toward it, unless the dog clearly moved (or the camera swung), when it jumps there.
nonisolated struct OutlineSmoother {
    /// How far toward each new box the outline moves (0 = never, 1 = all the way).
    static let followShare = 0.35
    /// A box whose middle moved more than this (as a fraction of the picture) is a real move.
    static let jumpDistance = 0.25

    private(set) var box: CGRect?

    /// Adds the dog's box in the newest frame (nil when no dog was found) and returns the outline.
    mutating func add(_ newBox: CGRect?) -> CGRect? {
        guard let newBox else {
            box = nil
            return nil
        }
        guard let old = box,
            hypot(newBox.midX - old.midX, newBox.midY - old.midY) <= Self.jumpDistance
        else {
            box = newBox
            return newBox
        }
        let share = Self.followShare
        box = CGRect(
            x: old.minX + (newBox.minX - old.minX) * share,
            y: old.minY + (newBox.minY - old.minY) * share,
            width: old.width + (newBox.width - old.width) * share,
            height: old.height + (newBox.height - old.height) * share)
        return box
    }
}

/// A rounded outline around a dog on the picture, in place of its skeleton.
struct DogOutline: View {
    /// The dog's box in Vision's coordinates (0 to 1, origin at the bottom left).
    let box: CGRect
    let videoSize: CGSize
    /// Joints mark the inside of the body, so the outline is drawn this share bigger all round.
    static let padding = 0.15

    var body: some View {
        GeometryReader { geometry in
            let videoRect = SkeletonOverlay.fillRect(for: videoSize, in: CGRect(origin: .zero, size: geometry.size))
            let topLeft = SkeletonOverlay.screenPoint(CGPoint(x: box.minX, y: box.maxY), in: videoRect)
            let bottomRight = SkeletonOverlay.screenPoint(CGPoint(x: box.maxX, y: box.minY), in: videoRect)
            let width = bottomRight.x - topLeft.x, height = bottomRight.y - topLeft.y
            let pad = max(12, Self.padding * max(width, height))
            RoundedRectangle(cornerRadius: 20)
                .stroke(.white, lineWidth: 3)
                .shadow(color: .black.opacity(0.5), radius: 3)
                .frame(width: width + 2 * pad, height: height + 2 * pad)
                .position(x: topLeft.x + width / 2, y: topLeft.y + height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
