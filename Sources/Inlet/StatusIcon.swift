import AppKit

/// The menu bar glyph: the app icon's island (notch shape with its artwork
/// square and equalizer bars cut out), as a template image so macOS tints it
/// for light and dark menu bars. Drawn as vectors, so it's sharp at any scale.
enum StatusIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 14), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(NSColor.black.cgColor)

            // Island: concave ears at the top, rounded bottom corners.
            let top: CGFloat = 2, bottom: CGFloat = 12, left: CGFloat = 3, right: CGFloat = 17
            let ear: CGFloat = 2, r: CGFloat = 3.2
            let island = CGMutablePath()
            island.move(to: CGPoint(x: left - ear, y: top))
            island.addQuadCurve(to: CGPoint(x: left, y: top + ear), control: CGPoint(x: left, y: top))
            island.addLine(to: CGPoint(x: left, y: bottom - r))
            island.addQuadCurve(to: CGPoint(x: left + r, y: bottom), control: CGPoint(x: left, y: bottom))
            island.addLine(to: CGPoint(x: right - r, y: bottom))
            island.addQuadCurve(to: CGPoint(x: right, y: bottom - r), control: CGPoint(x: right, y: bottom))
            island.addLine(to: CGPoint(x: right, y: top + ear))
            island.addQuadCurve(to: CGPoint(x: right + ear, y: top), control: CGPoint(x: right, y: top))
            island.closeSubpath()
            ctx.addPath(island)
            ctx.fillPath()

            // Cut-outs: artwork square and three equalizer bars.
            ctx.setBlendMode(.clear)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 5.2, y: 4.8, width: 4, height: 4),
                               cornerWidth: 1, cornerHeight: 1, transform: nil))
            for (x, h) in [(10.9, 3.0), (12.7, 5.0), (14.5, 2.4)] as [(CGFloat, CGFloat)] {
                ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 6.8 - h / 2, width: 1.2, height: h),
                                   cornerWidth: 0.6, cornerHeight: 0.6, transform: nil))
            }
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Inlet"
        return image
    }
}
