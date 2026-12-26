import AppKit
import CoreGraphics
import Foundation

// Deterministic rasterizer for the AsteroidLink app icon.
// Drawn during GitHub Actions build so no binary assets are needed in Git.
// Inspired by a dark phone + watch + wireless orbit concept.
let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(data: nil, width: size, height: size,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { fatalError("No graphics context") }

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    let values: [CGFloat] = [
        CGFloat((rgb >> 16) & 255) / 255,
        CGFloat((rgb >> 8) & 255) / 255,
        CGFloat(rgb & 255) / 255, alpha
    ]
    return CGColor(colorSpace: space, components: values)!
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

context.setFillColor(color(0x050c20))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
let backdrop = CGGradient(colorsSpace: space,
                          colors: [color(0x00184b), color(0x070d1c), color(0x070718)] as CFArray,
                          locations: [0, 0.5, 1])!
context.drawLinearGradient(backdrop, start: CGPoint(x: 100, y: 1000),
                           end: CGPoint(x: 1000, y: 0), options: [])

func device(_ rect: CGRect, radius: CGFloat) {
    context.saveGState()
    context.setShadow(offset: .zero, blur: 35, color: color(0x178efc, alpha: 0.35))
    context.setFillColor(color(0xddefff))
    context.addPath(rounded(rect, radius))
    context.fillPath()
    context.restoreGState()
    context.setFillColor(color(0x04122e))
    context.addPath(rounded(rect.insetBy(dx: 24, dy: 24), radius - 15))
    context.fillPath()
    let reflection = CGMutablePath()
    reflection.move(to: CGPoint(x: rect.minX + 33, y: rect.minY + 46))
    reflection.addLine(to: CGPoint(x: rect.maxX - 35, y: rect.maxY - 50))
    reflection.addLine(to: CGPoint(x: rect.maxX - 35, y: rect.minY + 46))
    reflection.closeSubpath()
    context.setFillColor(color(0x1273e7, alpha: 0.22))
    context.addPath(reflection)
    context.fillPath()
}

// Phone (left)
device(CGRect(x: 130, y: 172, width: 420, height: 680), radius: 80)
context.setFillColor(color(0xeaf4ff))
context.addPath(rounded(CGRect(x: 254, y: 798, width: 172, height: 34), 16))
context.fillPath()

// Watch straps (right)
context.setFillColor(color(0x445978))
context.addPath(rounded(CGRect(x: 676, y: 200, width: 176, height: 620), 35))
context.fillPath()
device(CGRect(x: 594, y: 320, width: 335, height: 365), radius: 76)

// Wireless connectivity
context.saveGState()
context.setShadow(offset: .zero, blur: 25, color: color(0x00d9f9, alpha: 0.8))
context.setStrokeColor(color(0x02d5fc))
context.setLineWidth(29)
context.setLineCap(.round)
for offset in [CGFloat(0), CGFloat(64)] {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 575 + offset, y: 440))
    path.addQuadCurve(to: CGPoint(x: 575 + offset, y: 590),
                      control: CGPoint(x: 500 + offset, y: 515))
    context.addPath(path)
    context.strokePath()
}
context.restoreGState()

// Blue orbital ellipse
context.saveGState()
context.setShadow(offset: .zero, blur: 22, color: color(0x0bdbff, alpha: 0.85))
context.setStrokeColor(color(0x10d9ff))
context.setLineWidth(22)
let orbit = CGMutablePath()
orbit.move(to: CGPoint(x: 88, y: 246))
orbit.addCurve(to: CGPoint(x: 970, y: 552),
               control1: CGPoint(x: 90, y: -10),
               control2: CGPoint(x: 770, y: 140))
context.addPath(orbit)
context.strokePath()
context.restoreGState()

// Orange upper accent
context.saveGState()
context.setShadow(offset: .zero, blur: 22, color: color(0xff9100, alpha: 0.65))
context.setStrokeColor(color(0xff9800))
context.setLineWidth(22)
context.setLineCap(.round)
let orange = CGMutablePath()
orange.move(to: CGPoint(x: 590, y: 720))
orange.addCurve(to: CGPoint(x: 945, y: 635),
                control1: CGPoint(x: 875, y: 915),
                control2: CGPoint(x: 1070, y: 775))
context.addPath(orange)
context.strokePath()
context.restoreGState()

let output = "Sources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
let url = URL(fileURLWithPath: output)
try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
guard let image = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else { fatalError("Failed to export PNG") }
try png.write(to: url)
print("Generated \(output)")
