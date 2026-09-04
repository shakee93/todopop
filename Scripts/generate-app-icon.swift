import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("usage: swift Scripts/generate-app-icon.swift <AppIcon.iconset>\n", stderr)
    exit(2)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let variants: [(pixels: Int, name: String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

func renderIcon(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.fileWriteUnknown)
    }

    let side = CGFloat(pixels)
    bitmap.size = NSSize(width: side, height: side)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }

    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()

    let inset = side * 0.055
    let tileRect = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
    let tile = NSBezierPath(
        roundedRect: tileRect,
        xRadius: side * 0.215,
        yRadius: side * 0.215
    )

    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
    shadow.shadowBlurRadius = side * 0.035
    shadow.shadowOffset = NSSize(width: 0, height: -side * 0.018)
    shadow.set()

    let gradient = NSGradient(colors: [
        NSColor(calibratedWhite: 0.30, alpha: 1),
        NSColor(calibratedWhite: 0.10, alpha: 1),
    ])!
    gradient.draw(in: tile, angle: -52)

    NSGraphicsContext.current?.saveGraphicsState()
    NSShadow().set()

    guard let base = NSImage(systemSymbolName: "checklist", accessibilityDescription: nil) else {
        throw CocoaError(.fileReadUnknown)
    }
    let font = NSImage.SymbolConfiguration(pointSize: side * 0.46, weight: .semibold)
    let palette = NSImage.SymbolConfiguration(paletteColors: [.white])
    guard let symbol = base.withSymbolConfiguration(font.applying(palette)) else {
        throw CocoaError(.fileReadUnknown)
    }

    let maximum = NSSize(width: side * 0.57, height: side * 0.57)
    let scale = min(maximum.width / symbol.size.width, maximum.height / symbol.size.height)
    let symbolSize = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
    let symbolRect = NSRect(
        x: (side - symbolSize.width) / 2,
        y: (side - symbolSize.height) / 2,
        width: symbolSize.width,
        height: symbolSize.height
    )
    symbol.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.current?.restoreGraphicsState()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

for variant in variants {
    let data = try renderIcon(pixels: variant.pixels)
    try data.write(to: output.appendingPathComponent(variant.name), options: .atomic)
}
