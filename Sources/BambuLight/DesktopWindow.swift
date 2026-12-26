import AppKit
import SwiftUI

/// The popover's contents as an ordinary window that can be moved, stays open, and comes back after a restart.
@MainActor
final class DesktopWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var isOpen = false
    private let printer: Printer
    private var window: NSWindow?
    private var tearing = false
    /// Called once the window has taken over from the popover.
    var onOpen: (() -> Void)?

    static let openKey = "desktopWindowOpen", onTopKey = "desktopWindowOnTop"
    private static let frameName = "BambuLightDesktopWindow"

    init(printer: Printer) {
        self.printer = printer
        super.init()
    }

    func restore() {
        if UserDefaults.standard.bool(forKey: Self.openKey) { open(activate: false) }
    }

    func toggle() { isOpen ? close() : open() }

    /// Opens the window with its top left corner at `corner`, or where it was last time.
    func open(at corner: NSPoint? = nil, activate: Bool = true) {
        let w = window ?? make()
        window = w
        if let corner { w.setFrameTopLeftPoint(corner) }
        applyLevel()
        if activate { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
        isOpen = true
        UserDefaults.standard.set(true, forKey: Self.openKey)
        if !tearing { DispatchQueue.main.async { self.onOpen?() } }      // the click that opened it may still be in the popover
    }

    func close() { window?.close() }

    func applyLevel() {
        window?.level = UserDefaults.standard.object(forKey: Self.onTopKey) as? Bool ?? true ? .floating : .normal
    }

    /// Lets the user pull the popover off the menu bar: opens the window in its place and keeps it under the pointer.
    func tearOff(from popover: NSWindow) {
        let start = NSEvent.mouseLocation, corner = NSPoint(x: popover.frame.minX, y: popover.frame.maxY)
        tearing = true
        popover.alphaValue = 0      // out of sight, but in place until the drag it started has ended
        open(at: corner)
        while let e = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            let now = NSEvent.mouseLocation
            window?.setFrameTopLeftPoint(NSPoint(x: corner.x + now.x - start.x, y: corner.y + now.y - start.y))
            if e.type == .leftMouseUp { break }
        }
        tearing = false
        DispatchQueue.main.async { self.onOpen?() }
    }

    func windowWillClose(_ notification: Notification) {
        // Drop the contents too, so the camera and animation stop.
        window?.saveFrame(usingName: Self.frameName)
        window?.contentView = nil
        window?.delegate = nil
        window = nil
        isOpen = false
        UserDefaults.standard.set(false, forKey: Self.openKey)
    }

    private func make() -> NSWindow {
        let size = Layout.size
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Bambu Light"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.isOpaque = false
        w.backgroundColor = .clear

        w.contentView = glassBackground(ContentView()
            .environment(\.isDesktopWindow, true)
            .environmentObject(printer).environmentObject(self))
        w.setContentSize(size)
        w.delegate = self
        if !w.setFrameUsingName(Self.frameName) || w.screen == nil { w.center() }
        w.setContentSize(size)      // a saved frame may come from a version with another size
        w.setFrameAutosaveName(Self.frameName)
        return w
    }
}

private struct IsDesktopWindowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside the desktop window, false in the menu bar popover.
    var isDesktopWindow: Bool {
        get { self[IsDesktopWindowKey.self] }
        set { self[IsDesktopWindowKey.self] = newValue }
    }
}

/// Empty area that moves the desktop window, or pulls the popover off the menu bar.
struct WindowDragArea: NSViewRepresentable {
    @EnvironmentObject var desktop: DesktopWindow
    @Environment(\.isDesktopWindow) private var isDesktopWindow

    final class Area: NSView {
        var onTear: ((NSWindow) -> Void)?
        private var start: NSPoint?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if onTear == nil { window?.performDrag(with: event) } else { start = event.locationInWindow }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let s = start, let window, let onTear else { return }
            let now = event.locationInWindow
            if hypot(now.x - s.x, now.y - s.y) > 8 { start = nil; onTear(window) }
        }
        override func mouseUp(with event: NSEvent) { start = nil }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ v: Area, context: Context) {
        v.onTear = isDesktopWindow ? nil : { [desktop] in desktop.tearOff(from: $0) }
    }
}
