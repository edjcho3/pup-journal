import CoreGraphics
import Testing

@testable import pupjournal

/// The outline around the dog on the live camera: steady while it holds still, quick when it moves.
struct DogOutlineTests {
    @Test func aWobblingBoxGivesASteadierOutline() {
        // Vision's box around a still dog wobbles by a few percent of the picture each frame.
        var smoother = OutlineSmoother()
        var largestOutlineStep = 0.0
        var previous: CGRect?
        for frame in 0..<30 {
            let wobble = frame.isMultiple(of: 2) ? 0.03 : -0.03
            let outline = smoother.add(CGRect(x: 0.3 + wobble, y: 0.3, width: 0.4, height: 0.3))!
            if let previous, frame > 5 { largestOutlineStep = max(largestOutlineStep, abs(outline.minX - previous.minX)) }
            previous = outline
        }
        // The raw box jumps 0.06 every frame; the outline moves much less.
        #expect(largestOutlineStep < 0.03)
    }

    @Test func theOutlineJumpsWhenTheDogReallyMoves() {
        var smoother = OutlineSmoother()
        _ = smoother.add(CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.2))
        let moved = CGRect(x: 0.6, y: 0.3, width: 0.2, height: 0.2)
        #expect(smoother.add(moved) == moved)
    }

    @Test func noDogMeansNoOutline() {
        var smoother = OutlineSmoother()
        _ = smoother.add(CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.2))
        #expect(smoother.add(nil) == nil)
    }
}
