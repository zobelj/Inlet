import AppKit

// Draws Inlet's app icon ("Ember": the expanded island glowing over a dusk
// gradient) as a 1024x1024 PNG on Apple's icon grid.
// Run scripts/make-icon.sh rather than this directly; it builds AppIcon.icns.
// Usage: swift design/icon/render.swift <output.png>

let S: CGFloat = 1024
let tile = CGRect(x: 100, y: 100, width: 824, height: 824) // Apple's icon grid
let cx = S / 2, top = tile.minY

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)!
}

/// The notch: hangs from `top`, concave "ears" at the top, rounded bottom corners.
/// Top-left-origin coordinates (the context is flipped).
func notch(w: CGFloat, h: CGFloat, ear: CGFloat, r: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let l = cx - w / 2, rt = cx + w / 2, b = top + h
    p.move(to: CGPoint(x: l - ear, y: top))
    p.addQuadCurve(to: CGPoint(x: l, y: top + ear), control: CGPoint(x: l, y: top))
    p.addLine(to: CGPoint(x: l, y: b - r))
    p.addQuadCurve(to: CGPoint(x: l + r, y: b), control: CGPoint(x: l, y: b))
    p.addLine(to: CGPoint(x: rt - r, y: b))
    p.addQuadCurve(to: CGPoint(x: rt, y: b - r), control: CGPoint(x: rt, y: b))
    p.addLine(to: CGPoint(x: rt, y: top + ear))
    p.addQuadCurve(to: CGPoint(x: rt + ear, y: top), control: CGPoint(x: rt, y: top))
    p.closeSubpath()
    return p
}

let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)

// Tile: Apple's corner radius (~22.4%), with a soft drop shadow.
let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0, 0.35))
ctx.addPath(shape); ctx.setFillColor(rgb(0)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape); ctx.clip()

// Background: dusk purple fading to near-black, lit warmly from the island.
ctx.drawLinearGradient(gradient([rgb(0x2a1f4f), rgb(0x0a0814)]),
                       start: CGPoint(x: cx, y: top), end: CGPoint(x: cx, y: tile.maxY), options: [])
let glowCenter = CGPoint(x: cx, y: top + 280)
ctx.drawRadialGradient(gradient([rgb(0xffc48a, 0.9), rgb(0xff7a8a, 0.4), rgb(0xff7a8a, 0)]),
                       startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: 520, options: [])

// The expanded island, glowing.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 110, color: rgb(0xffcf9e))
ctx.addPath(notch(w: 620, h: 300, ear: 56, r: 120)); ctx.setFillColor(rgb(0)); ctx.fillPath()
ctx.restoreGState()

// Album artwork.
let art = CGRect(x: cx - 250, y: top + 96, width: 150, height: 150)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: art, cornerWidth: 34, cornerHeight: 34, transform: nil)); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xfde68a), rgb(0xfb7185)]),
                       start: CGPoint(x: art.minX, y: art.minY), end: CGPoint(x: art.maxX, y: art.maxY), options: [])
ctx.restoreGState()

// Equalizer bars.
for (i, height) in ([70, 130, 95, 150, 60] as [CGFloat]).enumerated() {
    let bar = CGRect(x: cx + 20 + CGFloat(i) * 46, y: top + 171 - height / 2, width: 26, height: height)
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 13, cornerHeight: 13, transform: nil))
    ctx.setFillColor(rgb(0xffffff, 0.92)); ctx.fillPath()
}
ctx.restoreGState()

// Hairline edge highlight, as on Apple's icons.
ctx.addPath(shape); ctx.setStrokeColor(rgb(0xffffff, 0.08)); ctx.setLineWidth(2); ctx.strokePath()

let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
