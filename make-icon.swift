// Renders Resources/AppIcon.icns. Run: swift make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // Apple icon grid: 824pt rounded square centred on a 1024 canvas.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSColor.white.setFill()
    shape.fill()
    ctx.setShadow(offset: .zero, blur: 0)
    NSGradient(colors: [NSColor(red: 0.93, green: 0.18, blue: 0.55, alpha: 1),
                        NSColor(red: 0.17, green: 0.22, blue: 0.55, alpha: 1)])!
        .draw(in: shape, angle: -60)

    let car = NSImage(systemSymbolName: "car.side.fill", accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: 330, weight: .regular).applying(.init(paletteColors: [.white])))!
    car.draw(in: NSRect(x: 512 - car.size.width / 2, y: 270, width: car.size.width, height: car.size.height))

    // Euro badge, top right.
    let badge = NSRect(x: 600, y: 600, width: 230, height: 230)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: badge).fill()
    let euro = NSAttributedString(string: "€", attributes: [
        .font: NSFont.systemFont(ofSize: 160, weight: .heavy),
        .foregroundColor: NSColor(red: 0.86, green: 0.09, blue: 0.47, alpha: 1),
    ])
    let size = euro.size()
    euro.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try render(pt).write(to: iconset.appending(path: "icon_\(pt)x\(pt).png"))
    try render(pt * 2).write(to: iconset.appending(path: "icon_\(pt)x\(pt)@2x.png"))
}
try FileManager.default.createDirectory(at: URL(fileURLWithPath: "Resources"), withIntermediateDirectories: true)
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try p.run()
p.waitUntilExit()
try render(1024).write(to: URL(fileURLWithPath: "Resources/AppIcon-preview.png"))
