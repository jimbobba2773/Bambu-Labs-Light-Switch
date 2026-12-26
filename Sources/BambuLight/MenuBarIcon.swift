import AppKit

/// The menu bar glyph: a printer whose chamber is outlined when the light is off, solid when it is on, and struck through
/// when the printer isn't connected. Drawn as a template, so macOS colours it to suit the menu bar.
enum MenuBarIcon {
    enum State: CaseIterable { case off, on, disconnected }

    static func image(_ state: State) -> NSImage { images[state]! }

    private static let images = Dictionary(uniqueKeysWithValues: State.allCases.map { ($0, draw($0)) })

    private static func draw(_ state: State) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            let ctx = NSGraphicsContext.current!
            NSColor.black.set()
            func cut(_ body: () -> Void) {
                ctx.compositingOperation = .destinationOut; body(); ctx.compositingOperation = .sourceOver
            }
            let body = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 0.75, width: 17.5, height: 16.5), xRadius: 4.2, yRadius: 4.2)
            // Toolhead with its nozzle, and the print on the bed
            let head = NSBezierPath(roundedRect: NSRect(x: 6.9, y: 10.3, width: 6.2, height: 4), xRadius: 1, yRadius: 1)
            let nozzle = NSBezierPath()
            nozzle.move(to: NSPoint(x: 8.2, y: 10.6)); nozzle.line(to: NSPoint(x: 11.8, y: 10.6)); nozzle.line(to: NSPoint(x: 10, y: 8.1)); nozzle.close()
            let print = NSBezierPath(roundedRect: NSRect(x: 7.2, y: 4.4, width: 5.6, height: 2.8), xRadius: 0.6, yRadius: 0.6)
            let bed = NSBezierPath(roundedRect: NSRect(x: 4.4, y: 3.2, width: 11.2, height: 1.5), xRadius: 0.7, yRadius: 0.7)
            let parts = state == .disconnected ? [] : [head, nozzle, print, bed]

            body.lineWidth = 1.5
            body.stroke()
            if state == .on {
                body.fill()
                cut { parts.forEach { $0.fill() } }
            } else {
                parts.forEach { $0.fill() }
            }
            if state == .disconnected {
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 2.2, y: 16.6)); slash.line(to: NSPoint(x: 17.8, y: 1.4))
                slash.lineCapStyle = .round
                cut { slash.lineWidth = 4.4; slash.stroke() }
                slash.lineWidth = 1.6; slash.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
