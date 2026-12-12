// Generates Resources/AppIcon.icns for QuickShot.
// Run: swift scripts/make_icon.swift
import AppKit

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func render(size: Int) -> Data? {
    let side = CGFloat(size)
    let image = NSImage(size: NSSize(width: side, height: side))
    image.lockFocus()

    // Rounded squircle background with a soft vertical gradient.
    let inset = side * 0.045
    let rect = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: side * 0.22, yRadius: side * 0.22)
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.11, green: 0.42, blue: 0.50, alpha: 1),
        NSColor(calibratedRed: 0.05, green: 0.22, blue: 0.32, alpha: 1)
    ])
    gradient?.draw(in: path, angle: -90)

    // Subtle inner highlight.
    NSColor.white.withAlphaComponent(0.10).setStroke()
    path.lineWidth = max(1, side * 0.008)
    path.stroke()

    // White viewfinder glyph.
    let config = NSImage.SymbolConfiguration(pointSize: side * 0.42, weight: .medium)
        .applying(.init(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let symbolSize = symbol.size
        let scale = min(1, (side * 0.62) / max(symbolSize.width, symbolSize.height))
        let drawSize = NSSize(width: symbolSize.width * scale, height: symbolSize.height * scale)
        symbol.draw(in: NSRect(
            x: (side - drawSize.width) / 2,
            y: (side - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        ))
    }

    // Red annotation frame: distinguishes this build from the stable QuickShot.
    let frame = NSRect(x: side * 0.22, y: side * 0.22,
                       width: side * 0.56, height: side * 0.56)
    let framePath = NSBezierPath(roundedRect: frame, xRadius: side * 0.05, yRadius: side * 0.05)
    NSColor(srgbRed: 0.94, green: 0.16, blue: 0.13, alpha: 1).setStroke()
    framePath.lineWidth = max(2, side * 0.035)
    framePath.stroke()

    image.unlockFocus()

    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
    rep.size = NSSize(width: side, height: side)
    return rep.representation(using: .png, properties: [:])
}

for size in sizes {
    guard let data = render(size: size) else {
        print("failed to render \(size)")
        continue
    }
    let name = size >= 512 ? "icon_\(size/2)x\(size/2)@2x.png" : "icon_\(size)x\(size).png"
    try? data.write(to: iconset.appendingPathComponent(name))
}
if let big = render(size: 1024) {
    try? big.write(to: iconset.appendingPathComponent("icon_512x512@2x.png"))
}
print("iconset written to \(iconset.path)")
