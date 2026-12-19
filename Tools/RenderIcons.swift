import AppKit

/** Render each size directly from the vector master for the macOS icon set. */
func render(_ name: String) throws {
    let source = URL(fileURLWithPath: "Assets/\(name).svg")
    guard let icon = NSImage(contentsOf: source) else {
        fatalError("Cannot load \(source.path)")
    }

    let folder = URL(fileURLWithPath: "build/\(name).iconset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            NSGraphicsContext.restoreGraphicsState()

            let suffix = scale == 2 ? "@2x" : ""
            let file = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: file)
        }
    }
}

try render("Light")
try render("Dark")
