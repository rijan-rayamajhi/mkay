// Draws the app icon: swift Tools/make-icon.swift Mkay/Assets.xcassets/AppIcon.appiconset
import AppKit
let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func color(_ hex: Int) -> NSColor { NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1) }
func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    tile.addClip()
    NSGradient(starting: color(0x0B0C10), ending: color(0x3A3D47))!.draw(in: tile, angle: 90)
    let edge = NSBezierPath(roundedRect: NSRect(x: 104, y: 104, width: 816, height: 816), xRadius: 182, yRadius: 182)
    edge.lineWidth = 8; NSColor.white.withAlphaComponent(0.16).setStroke(); edge.stroke()
    let play = NSBezierPath(); play.move(to: NSPoint(x: 420, y: 690)); play.line(to: NSPoint(x: 420, y: 334)); play.line(to: NSPoint(x: 712, y: 512)); play.close()
    play.lineJoinStyle = .round; play.lineWidth = 70; NSColor.white.set(); play.fill(); play.stroke()
    return rep.representation(using: .png, properties: [:])!
}
var images: [String] = []
for size in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let name = "icon_\(size)@\(scale)x.png"
    try draw(size * scale).write(to: folder.appending(path: name))
    images.append("{\"idiom\":\"mac\",\"size\":\"\(size)x\(size)\",\"scale\":\"\(scale)x\",\"filename\":\"\(name)\"}")
} }
try "{\"images\":[\(images.joined(separator: ","))],\"info\":{\"author\":\"xcode\",\"version\":1}}".write(to: folder.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
