// MakeIcon: draws Pup Journal's app icon, a white paw print on a grass-green background,
// as the 1024×1024 PNG that Xcode needs. iOS rounds the corners itself.
//
// Usage: swiftc -O Tools/MakeIcon/main.swift -o build/MakeIcon && ./build/MakeIcon <output.png>

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let grassLight = CGColor(red: 0.42, green: 0.71, blue: 0.27, alpha: 1)
let grassDark = CGColor(red: 0.25, green: 0.53, blue: 0.17, alpha: 1)
let pawColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

guard CommandLine.arguments.count == 2 else {
    print("Usage: MakeIcon <output.png>")
    exit(1)
}
guard
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { exit(1) }

// Background: grass green, slightly lighter at the top. (Core Graphics puts y = 0 at the bottom.)
let gradient = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [grassDark, grassLight] as CFArray, locations: [0, 1])!
context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size), options: [])

/// Fills an ellipse of the given size centered at a point, turned by `degrees`.
func fillEllipse(centerX: Double, centerY: Double, width: Double, height: Double, degrees: Double) {
    context.saveGState()
    context.translateBy(x: centerX, y: centerY)
    context.rotate(by: degrees * .pi / 180)
    context.fillEllipse(in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
    context.restoreGState()
}

context.setFillColor(pawColor)
// Main pad: a wide, soft heart-like shape built from three overlapping ellipses.
fillEllipse(centerX: 512, centerY: 390, width: 340, height: 270, degrees: 0)
fillEllipse(centerX: 432, centerY: 340, width: 190, height: 170, degrees: 20)
fillEllipse(centerX: 592, centerY: 340, width: 190, height: 170, degrees: -20)
// Four toes in an arc above the pad, tilted outward.
fillEllipse(centerX: 300, centerY: 560, width: 130, height: 170, degrees: 25)
fillEllipse(centerX: 418, centerY: 690, width: 140, height: 185, degrees: 8)
fillEllipse(centerX: 606, centerY: 690, width: 140, height: 185, degrees: -8)
fillEllipse(centerX: 724, centerY: 560, width: 130, height: 170, degrees: -25)

guard let image = context.makeImage(),
    let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
print("Saved \(CommandLine.arguments[1])")
