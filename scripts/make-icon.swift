// Draws the app icon and writes it as an .icns file, with CoreGraphics only.
// Usage: swiftc scripts/make-icon.swift -o make-icon && ./make-icon AppIcon.icns
// It writes the .icns itself instead of calling iconutil, which fails inside the Claude Code sandbox.
// Shapes are drawn by hand: Apple's licence does not allow SF Symbols in app icons.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Coordinates are on Apple's 1024-point icon grid, origin bottom-left.
func draw(_ c: CGContext) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the tile, inside the grid's margin.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.35))
    c.addPath(shape)
    c.setFillColor(CGColor(red: 0.2, green: 0.15, blue: 0.6, alpha: 1))
    c.fillPath()
    c.restoreGState()

    // Violet gradient, lighter at the top.
    c.saveGState()
    c.addPath(shape)
    c.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(red: 0.55, green: 0.42, blue: 1.0, alpha: 1),
            CGColor(red: 0.24, green: 0.16, blue: 0.70, alpha: 1),
        ] as CFArray,
        locations: [0, 1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()

    // White keyhole: a circle over a flared stem.
    let stem = CGMutablePath()
    stem.move(to: CGPoint(x: 512 - 62, y: 600))
    stem.addLine(to: CGPoint(x: 512 + 62, y: 600))
    stem.addLine(to: CGPoint(x: 512 + 105, y: 300))
    stem.addLine(to: CGPoint(x: 512 - 105, y: 300))
    stem.closeSubpath()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -6), blur: 16, color: CGColor(gray: 0, alpha: 0.25))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fillEllipse(in: CGRect(x: 512 - 125, y: 600 - 125, width: 250, height: 250))
    c.addPath(stem)
    c.fillPath()
    c.endTransparencyLayer()
    c.restoreGState()
}

func png(pixels: Int) -> Data {
    let c = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(c)
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("cannot encode a \(pixels)px PNG") }
    return data as Data
}

func bigEndian(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }

// ICNS: "icns", total length, then one (type, length, PNG) entry per size. Lengths include their 8-byte headers.
let types: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("ic11", 32), ("ic12", 64), ("ic07", 128),
    ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024),
]
var body = Data()
for (type, pixels) in types {
    let image = png(pixels: pixels)
    body += Data(type.utf8) + bigEndian(8 + image.count) + image
}
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
try (Data("icns".utf8) + bigEndian(8 + body.count) + body).write(to: URL(fileURLWithPath: out))
