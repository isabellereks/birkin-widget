import AppKit
import SwiftUI

/// A tiny Birkin silhouette for the menu bar. Drawn as a template image so it
/// matches the other menu bar icons in light and dark mode.
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()

            // Body: almost square, slightly wider at the base.
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 2.2, y: 1.2))
            body.line(to: NSPoint(x: 15.8, y: 1.2))
            body.line(to: NSPoint(x: 15.2, y: 9.2))
            body.line(to: NSPoint(x: 2.8, y: 9.2))
            body.close()
            body.lineJoinStyle = .round
            body.fill()

            // Handles.
            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 6.2, y: 9.5))
            handle.curve(to: NSPoint(x: 11.8, y: 9.5),
                         controlPoint1: NSPoint(x: 6.2, y: 15.4),
                         controlPoint2: NSPoint(x: 11.8, y: 15.4))
            handle.lineWidth = 1.5
            handle.lineCapStyle = .round
            handle.stroke()

            // Flap edge and turn-lock, knocked out of the body.
            NSGraphicsContext.current?.compositingOperation = .clear
            let flap = NSBezierPath()
            flap.move(to: NSPoint(x: 2.6, y: 6.4))
            flap.line(to: NSPoint(x: 15.4, y: 6.4))
            flap.lineWidth = 0.9
            flap.stroke()
            NSBezierPath(roundedRect: NSRect(x: 7.8, y: 5.2, width: 2.4, height: 2.2), xRadius: 0.5, yRadius: 0.5).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// Menu bar label: the bag, plus how many things are in it.
struct MenuBarLabel: View {
    @ObservedObject var model: BagModel

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: MenuBarIcon.image)
            if !model.items.isEmpty {
                Text(model.items.count.formatted())
                    .monospacedDigit()
            }
        }
    }
}
