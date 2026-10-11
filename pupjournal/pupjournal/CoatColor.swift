import CoreGraphics

/// The average color of a dog's body, used to tell two dogs apart.
nonisolated struct CoatColor: Equatable, Sendable {
    /// Red, green and blue from 0 to 1.
    var red: Double
    var green: Double
    var blue: Double

    /// How different two coats look. Brightness counts for less than hue, because lighting
    /// changes brightness as a dog moves around a room but rarely changes its color.
    func distance(to other: CoatColor) -> Double {
        let brightness = (red + green + blue) / 3, otherBrightness = (other.red + other.green + other.blue) / 3
        let hue = [red - brightness - (other.red - otherBrightness),
                   green - brightness - (other.green - otherBrightness),
                   blue - brightness - (other.blue - otherBrightness)]
        let hueDistance = hue.map { $0 * $0 }.reduce(0, +).squareRoot()
        return hueDistance + 0.2 * abs(brightness - otherBrightness)
    }
}

/// The pixels of one video frame, for sampling colors at points Vision found.
nonisolated struct FramePixels {
    let width: Int
    let height: Int
    private let rgba: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        rgba = pixels
    }

    /// The average color in a small square around each point (normalized, origin bottom left).
    func averageColor(around points: [CGPoint]) -> CoatColor? {
        let radius = max(2, width / 50)
        var red = 0, green = 0, blue = 0, count = 0
        for point in points {
            let centerX = Int(point.x * Double(width)), centerY = Int((1 - point.y) * Double(height))
            for y in max(0, centerY - radius)..<min(height, centerY + radius) {
                for x in max(0, centerX - radius)..<min(width, centerX + radius) {
                    let offset = (y * width + x) * 4
                    red += Int(rgba[offset])
                    green += Int(rgba[offset + 1])
                    blue += Int(rgba[offset + 2])
                    count += 1
                }
            }
        }
        guard count > 0 else { return nil }
        let scale = 255.0 * Double(count)
        return CoatColor(red: Double(red) / scale, green: Double(green) / scale, blue: Double(blue) / scale)
    }
}
