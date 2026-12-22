// Fresco Node — the iMac's own screen: big node number, status lines, red border while locked.
import AppKit

struct StatusContent: Equatable {
    var number = 0
    var hue = 0.0
    var name = ""
    var lines: [String] = []
    var warnings: [String] = []
    var locked = false
}

final class StatusView: NSView {
    var content = StatusContent() {
        didSet { if content != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.06, alpha: 1).setFill()
        bounds.fill()

        let c = content
        let colour = c.number > 0
            ? NSColor(calibratedHue: CGFloat(c.hue), saturation: 0.75, brightness: 1, alpha: 1)
            : NSColor(calibratedWhite: 0.35, alpha: 1)
        let h = bounds.height

        if c.locked {
            let banner = "PLAYING — LOCKED" as NSString
            banner.draw(at: NSPoint(x: 60, y: 50), withAttributes: [
                .font: NSFont.systemFont(ofSize: h * 0.035, weight: .heavy),
                .foregroundColor: NSColor.systemRed
            ])
        }

        let number = (c.number > 0 ? "\(c.number)" : "–") as NSString
        let numberFont = NSFont.systemFont(ofSize: h * 0.42, weight: .heavy)
        number.draw(at: NSPoint(x: 60, y: h * 0.1), withAttributes: [.font: numberFont, .foregroundColor: colour])

        var y = h * 0.62
        (c.name as NSString).draw(at: NSPoint(x: 64, y: y), withAttributes: [
            .font: NSFont.systemFont(ofSize: h * 0.04, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        y += h * 0.065
        let lineFont = NSFont.monospacedSystemFont(ofSize: max(13, h * 0.02), weight: .regular)
        for line in c.lines {
            (line as NSString).draw(at: NSPoint(x: 64, y: y), withAttributes: [.font: lineFont, .foregroundColor: NSColor(calibratedWhite: 0.8, alpha: 1)])
            y += lineFont.pointSize * 1.5
        }
        for w in c.warnings {
            ("⚠︎ " + w as NSString).draw(at: NSPoint(x: 64, y: y), withAttributes: [.font: lineFont, .foregroundColor: NSColor.systemOrange])
            y += lineFont.pointSize * 1.5
        }

        if c.locked {
            let border: CGFloat = 28
            let path = NSBezierPath(rect: bounds.insetBy(dx: border / 2, dy: border / 2))
            path.lineWidth = border
            NSColor.systemRed.setStroke()
            path.stroke()
        }
    }
}

/// Borderless full-screen window. It can take key focus, so it can swallow keys while locked.
final class ShowWindow: NSWindow {
    var allowClose = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performClose(_ sender: Any?) {
        if allowClose { super.performClose(sender) }
    }
}
