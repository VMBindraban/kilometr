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

    // The larger train and lower car share a baseline at small Dock sizes.
    func symbol(_ name: String, in box: CGRect) {
        let config = NSImage.SymbolConfiguration(pointSize: 300, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
        let scale = min(box.width / image.size.width, box.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: box.midX - size.width / 2, y: box.minY, width: size.width, height: size.height))
    }
    symbol("tram.fill", in: CGRect(x: 181, y: 331, width: 318, height: 405))
    symbol("car.fill", in: CGRect(x: 520, y: 334, width: 330, height: 275))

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
