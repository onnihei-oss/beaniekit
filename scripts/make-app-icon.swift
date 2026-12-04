// Draws the BeanieKit app icon and writes it as an .icns file.
// Usage: swift scripts/make-app-icon.swift <output.icns>
import AppKit

func color(_ hex: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1)
}

func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    NSPoint(x: x, y: y)
}

let teal = color(0x65C9BC)
let tealDark = color(0x4FAEA2)
let brass = color(0xDAB76C)
let brassDark = color(0xBF9B50)
let cream = color(0xF5EAD4)

/// Draws the icon on a 1024x1024 canvas (origin bottom-left).
func drawIcon() {
    // Rounded square: 100 px margin, corner radius 22.5% of its side.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let corner = body.width * 0.225
    let shape = NSBezierPath(roundedRect: body, xRadius: corner, yRadius: corner)
    NSGradient(starting: color(0x222E35), ending: color(0x151C22))?.draw(in: shape, angle: -90)

    // Dome.
    let dome = NSBezierPath()
    dome.move(to: point(270, 370))
    dome.curve(to: point(512, 690), controlPoint1: point(270, 570), controlPoint2: point(370, 690))
    dome.curve(to: point(754, 370), controlPoint1: point(654, 690), controlPoint2: point(754, 570))
    dome.close()
    teal.setFill()
    dome.fill()

    // Rib lines, clipped to the dome.
    NSGraphicsContext.saveGraphicsState()
    dome.addClip()
    tealDark.setStroke()
    for i in -2...2 {
        let offset = CGFloat(i)
        let rib = NSBezierPath()
        rib.lineWidth = 12
        rib.lineCapStyle = .round
        rib.move(to: point(512 + offset * 20, 700))
        rib.curve(
            to: point(512 + offset * 92, 380),
            controlPoint1: point(512 + offset * 70, 600),
            controlPoint2: point(512 + offset * 100, 500))
        rib.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()

    // Folded cuff with a few stitch ticks.
    let cuff = NSBezierPath(roundedRect: NSRect(x: 245, y: 300, width: 534, height: 100), xRadius: 34, yRadius: 34)
    brass.setFill()
    cuff.fill()
    brassDark.setStroke()
    for i in -3...3 {
        let tick = NSBezierPath()
        tick.lineWidth = 10
        tick.lineCapStyle = .round
        tick.move(to: point(512 + CGFloat(i) * 70, 325))
        tick.line(to: point(512 + CGFloat(i) * 70, 375))
        tick.stroke()
    }

    // Pom-pom.
    cream.setFill()
    NSBezierPath(ovalIn: NSRect(x: 512 - 70, y: 695 - 8, width: 140, height: 140)).fill()
}

func render(size: Int, drawing: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    drawing()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else {
    fail("usage: swift scripts/make-app-icon.swift <output.icns>")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])

let master = render(size: 1024, drawing: drawIcon)
let workDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("beanie-icon-\(UUID().uuidString)")
let iconset = workDir.appendingPathComponent("AppIcon.iconset")

do {
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = base * scale
            let rep = render(size: pixels) {
                master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            }
            let suffix = scale == 2 ? "@2x" : ""
            try writePNG(rep, to: iconset.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
        }
    }

    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconset.path, "-o", output.path]
    try tool.run()
    tool.waitUntilExit()
    try? FileManager.default.removeItem(at: workDir)
    if tool.terminationStatus != 0 {
        fail("iconutil failed with status \(tool.terminationStatus)")
    }
} catch {
    try? FileManager.default.removeItem(at: workDir)
    fail("error: \(error)")
}
