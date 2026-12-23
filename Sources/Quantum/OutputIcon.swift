// The menu bar icon, also used in the panel. The shape tells the state, never
// the color: two speakers (stereo), one (mono), two crossed out (muted), a
// dashed box with an exclamation mark (card not connected).
// Drawn on the 22 x 20 grid of docs/mockup/index.html.

import AppKit
import OutputModel

@MainActor
enum OutputIcon {
    static func image(for look: OutputModel.Look, width: CGFloat = 22) -> NSImage {
        let size = NSSize(width: width, height: width * 20 / 22)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: size.width / 22, y: size.width / 22)
            draw(look, in: context)
            return true
        }
        image.isTemplate = true
        return image
    }

    private nonisolated static func draw(_ look: OutputModel.Look, in context: CGContext) {
        context.setLineCap(.round)
        context.setLineWidth(1.5)
        context.setStrokeColor(.black)
        switch look {
        case .stereo:
            speaker(2.5, in: context)
            speaker(12.5, in: context)
        case .mono:
            speaker(7.5, in: context)
        case .muted:
            box(CGRect(x: 2.5, y: 3, width: 7, height: 14), in: context)
            box(CGRect(x: 12.5, y: 3, width: 7, height: 14), in: context)
            // A transparent gap around the slash keeps it readable.
            context.setBlendMode(.clear)
            line(2.5, 18, 19.5, 2, width: 6.4, in: context)
            context.setBlendMode(.normal)
            line(2.5, 18, 19.5, 2, width: 2.2, in: context)
        case .notConnected:
            context.setLineDash(phase: 0, lengths: [2.6, 2.4])
            box(CGRect(x: 2.5, y: 3, width: 17, height: 14), in: context)
            context.setLineDash(phase: 0, lengths: [])
            line(11, 6.2, 11, 10.8, width: 2, in: context)
            line(11, 13.4, 11, 13.8, width: 2, in: context)
        }
    }

    private nonisolated static func speaker(_ x: CGFloat, in context: CGContext) {
        box(CGRect(x: x, y: 3, width: 7, height: 14), in: context)
        context.strokeEllipse(in: CGRect(x: x + 1.4, y: 9.9, width: 4.2, height: 4.2))
        context.strokeEllipse(in: CGRect(x: x + 2.8, y: 5.9, width: 1.4, height: 1.4))
    }

    private nonisolated static func box(_ rect: CGRect, in context: CGContext) {
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.strokePath()
    }

    private nonisolated static func line(
        _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, width: CGFloat, in context: CGContext
    ) {
        context.setLineWidth(width)
        context.move(to: CGPoint(x: x1, y: y1))
        context.addLine(to: CGPoint(x: x2, y: y2))
        context.strokePath()
    }
}
