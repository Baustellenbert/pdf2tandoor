// Zeichnet das App-Symbol: swift symbol.swift ziel.iconset
import AppKit

let ordner = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
for (punkte, faktor) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = punkte * faktor, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let flaeche = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSColor(red: 0.17, green: 0.42, blue: 0.31, alpha: 1).setFill()
    NSBezierPath(roundedRect: flaeche, xRadius: s * 0.18, yRadius: s * 0.18).fill()
    let stil = NSImage.SymbolConfiguration(pointSize: s * 0.42, weight: .medium)
        .applying(.init(paletteColors: [NSColor(red: 1, green: 0.96, blue: 0.88, alpha: 1)]))
    let bild = NSImage(systemSymbolName: "fork.knife", accessibilityDescription: nil)!.withSymbolConfiguration(stil)!
    bild.draw(in: NSRect(x: (s - bild.size.width) / 2, y: (s - bild.size.height) / 2, width: bild.size.width, height: bild.size.height))
    NSGraphicsContext.current?.flushGraphics()
    try rep.representation(using: .png, properties: [:])!
        .write(to: ordner.appendingPathComponent("icon_\(punkte)x\(punkte)\(faktor == 2 ? "@2x" : "").png"))
}
