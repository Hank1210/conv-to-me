// Zeichnet das App-Symbol von Conv to me als PNG mit 1024 × 1024 Pixeln.
// Aufruf: swift Scripts/make-icon.swift <Ziel.png>. build-app.sh macht daraus mit iconutil die AppIcon.icns.
// Das Symbol entsteht beim Bauen, damit keine Binärdatei im Repo liegt. Stil wie bei den Schwester-Apps: Verlauf,
// weißes Papier, oranges Abzeichen; hier himbeerrot mit Foto und Dokument und zwei Pfeilen im Kreis. Keine SF Symbols,
// Apple erlaubt sie nicht in App-Symbolen.
import AppKit

func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func path(_ points: [(Double, Double)]) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: points[0].0, y: points[0].1))
    for point in points.dropFirst() { path.line(to: NSPoint(x: point.0, y: point.1)) }
    return path
}

func circle(_ center: NSPoint, _ radius: Double) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
}

func withShadow(_ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = rgb(0x000000, alpha: 0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.shadowBlurRadius = 20
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

let size = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Hintergrund: abgerundetes Quadrat im Raster der macOS-Symbole (824 von 1024), oben hell, unten dunkel.
let background = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: rgb(0xE0527A), ending: rgb(0x861B45))!.draw(in: background, angle: -90)

// Foto, liegt hinten.
let photo = NSRect(x: 404, y: 440, width: 420, height: 372)
withShadow {
    NSColor.white.setFill()
    photo.fill()
}
let scene = photo.insetBy(dx: 32, dy: 32)
NSGraphicsContext.saveGraphicsState()
scene.clip()
rgb(0xFBDDE6).setFill()
scene.fill()
rgb(0xFFC94D).setFill()
circle(NSPoint(x: 640, y: 716), 34).fill()
rgb(0xC43C66).setFill()
path([(520, 440), (720, 672), (860, 520), (860, 440)]).fill()
NSGraphicsContext.restoreGraphicsState()

// Dokument mit umgeknickter Ecke, liegt vorn.
let left = 200.0, right = 560.0, bottom = 212.0, top = 700.0, fold = 96.0
withShadow {
    NSColor.white.setFill()
    path([(left, bottom), (left, top), (right - fold, top), (right, top - fold), (right, bottom)]).fill()
}
rgb(0xF6C6D4).setFill()
path([(right - fold, top), (right - fold, top - fold), (right, top - fold)]).fill()
rgb(0xD59AAC).setFill()
for (row, width) in [168.0, 264, 264, 264, 200].enumerated() {
    let line = NSRect(x: left + 48, y: top - 112 - Double(row) * 66, width: width, height: 26)
    NSBezierPath(roundedRect: line, xRadius: 13, yRadius: 13).fill()
}

// Abzeichen unten rechts: weißer Ring, orange Fläche, zwei Pfeile im Kreis (umwandeln).
let center = NSPoint(x: 700, y: 318)
withShadow {
    NSColor.white.setFill()
    circle(center, 159).fill()
}
rgb(0xF08C1E).setFill()
circle(center, 145).fill()
NSColor.white.set()
let radius = 72.0
for start in [160.0, 340.0] {
    // Im Uhrzeigersinn; die Spitze sitzt am Ende des Bogens.
    let end = start - 118
    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
    arc.lineWidth = 26
    arc.stroke()
    let angle = end * .pi / 180
    let (x, y) = (cos(angle), sin(angle))
    let base = (center.x + radius * x, center.y + radius * y)
    path([(base.0 + 42 * x, base.1 + 42 * y), (base.0 - 42 * x, base.1 - 42 * y), (base.0 + 60 * y, base.1 - 60 * x)]).fill()
}

NSGraphicsContext.restoreGraphicsState()
let url = URL(fileURLWithPath: CommandLine.arguments[1])
try rep.representation(using: .png, properties: [:])!.write(to: url)
