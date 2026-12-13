// Рисует значок MenuFold: swift scripts/make-icon.swift Resources/MenuFoldIcon.icns
import AppKit

func render(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    // Тело значка по сетке macOS: 824 из 1024, скругление ~185.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.shadowBlurRadius = 24 * s
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor(srgbRed: 0.33, green: 0.38, blue: 0.98, alpha: 1),
                        NSColor(srgbRed: 0.14, green: 0.15, blue: 0.42, alpha: 1)])!
        .draw(in: shape, angle: -90)

    // Строка меню.
    let bar = NSRect(x: 170 * s, y: 432 * s, width: 684 * s, height: 160 * s)
    NSColor.white.withAlphaComponent(0.14).setFill()
    NSBezierPath(roundedRect: bar, xRadius: 80 * s, yRadius: 80 * s).fill()

    // Значки, уходящие влево: меньше и прозрачнее.
    let dots: [(x: CGFloat, r: CGFloat, a: CGFloat)] = [(470, 38, 0.95), (370, 31, 0.6), (285, 24, 0.32), (222, 17, 0.14)]
    for d in dots {
        NSColor.white.withAlphaComponent(d.a).setFill()
        NSBezierPath(ovalIn: NSRect(x: (d.x - d.r) * s, y: (512 - d.r) * s, width: 2 * d.r * s, height: 2 * d.r * s)).fill()
    }

    // Черта-разделитель.
    NSColor.white.withAlphaComponent(0.85).setFill()
    NSBezierPath(roundedRect: NSRect(x: 562 * s, y: 462 * s, width: 16 * s, height: 100 * s), xRadius: 8 * s, yRadius: 8 * s).fill()

    // Стрелка.
    let chevron = NSBezierPath()
    chevron.move(to: NSPoint(x: 740 * s, y: 572 * s))
    chevron.line(to: NSPoint(x: 676 * s, y: 512 * s))
    chevron.line(to: NSPoint(x: 740 * s, y: 452 * s))
    chevron.lineWidth = 34 * s
    chevron.lineCapStyle = .round
    chevron.lineJoinStyle = .round
    NSColor.white.setStroke()
    chevron.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("MenuFoldIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let data = render(size: CGFloat(base * scale)).representation(using: .png, properties: [:])!
        try data.write(to: iconset.appendingPathComponent(name))
    }
}
try render(size: 1024).representation(using: .png, properties: [:])!
    .write(to: output.deletingPathExtension().appendingPathExtension("png"))
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
