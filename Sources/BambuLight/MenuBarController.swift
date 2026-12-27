import AppKit
import Combine
import SwiftUI

/// The menu bar icon. A click shows the popover, or the desktop window when that is open, so there is only ever one.
/// A right-click switches the light.
@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let printer: Printer
    private let desktop: DesktopWindow
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private(set) var panel: NSPanel?
    private var closedAt = Date.distantPast
    private var clickMonitor: Any?
    private var changes: AnyCancellable?

    var isPanelOpen: Bool { panel?.isVisible == true }

    init(printer: Printer, desktop: DesktopWindow) {
        self.printer = printer
        self.desktop = desktop
        super.init()
        if let b = item.button {
            b.target = self
            b.action = #selector(clicked)
            b.sendAction(on: [.leftMouseDown, .rightMouseDown])
            b.imagePosition = .imageLeading
            b.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        }
        updateIcon()
        changes = printer.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateIcon(); self?.fitPanel() }
        desktop.onOpen = { [weak self] in self?.discardPanel() }
    }

    // MARK: Icon

    /// Printer glyph showing the light state, plus the print percentage when that is turned on in settings.
    private func updateIcon() {
        guard let b = item.button else { return }
        let image = MenuBarIcon.image(!printer.connected ? .disconnected : printer.lightOn ? .on : .off)
        if b.image !== image { b.image = image }
        var title = ""
        if printer.menuBarProgress, printer.connected, printer.phase.isActive, let v = printer.progress { title = " \(v)%" }
        if b.title != title { b.title = title }
        let state = !printer.connected ? "printer not connected" : "light \(printer.lightOn ? "on" : "off")"
        b.setAccessibilityLabel("Bambu Light, \(state)\(title)")
        b.toolTip = printer.connected ? "Right-click to turn the light \(printer.lightOn ? "off" : "on")" : nil
    }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        let secondary = e?.type == .rightMouseDown || (e?.type == .leftMouseDown && e?.modifierFlags.contains(.control) == true)
        // Without a connection there is no light to switch; the window says what's wrong.
        if secondary, printer.toggleLight() { return }
        if desktop.isOpen { desktop.open() }
        else if isPanelOpen { closePanel() }
        else if Date().timeIntervalSince(closedAt) > 0.25 { openPanel() }      // else this same click just closed it
    }

    /// Brings up whichever window is in use.
    func show() {
        if desktop.isOpen { desktop.open() } else if !isPanelOpen { openPanel() }
    }

    // MARK: Popover

    private func openPanel() {
        guard let button = item.button, let anchor = button.window else { return }
        let p = panel ?? makePanel()
        panel = p
        let icon = anchor.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (anchor.screen ?? NSScreen.main)?.visibleFrame ?? icon
        fitPanel()
        let x = max(screen.minX + 8, min(icon.minX, screen.maxX - p.frame.width - 8))
        p.setFrameTopLeftPoint(NSPoint(x: x, y: min(icon.minY, screen.maxY) - 5))
        p.makeKeyAndOrderFront(nil)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
        DispatchQueue.main.async { [weak self] in button.highlight(self?.isPanelOpen == true) }     // after the click's own highlight ends
    }

    /// Follows the height the contents need, keeping the top edge in place.
    private func fitPanel() {
        guard let p = panel, p.frame.size != printer.popoverSize else { return }
        let size = printer.popoverSize
        p.setFrame(NSRect(x: p.frame.minX, y: p.frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    private func closePanel() {
        guard isPanelOpen else { return }
        panel?.orderOut(nil)
        closedAt = Date()
        item.button?.highlight(false)
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
    }

    /// Frees the popover while the desktop window stands in for it.
    private func discardPanel() {
        closePanel()
        panel?.delegate = nil
        panel?.contentView = nil
        panel = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // While being pulled off the menu bar it is see-through, and has to stay until the drag ends.
        if panel?.alphaValue == 1 { closePanel() }
    }

    private func makePanel() -> NSPanel {
        let p = PopoverPanel(contentRect: NSRect(origin: .zero, size: Layout.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.animationBehavior = .utilityWindow
        p.contentView = glassBackground(cornerRadius: 14, ContentView().environmentObject(printer).environmentObject(desktop))
        p.delegate = self
        return p
    }
}

/// Borderless windows normally refuse the keyboard, which the setup fields need.
private final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The app's contents on the system's frosted window background.
@MainActor
func glassBackground<V: View>(cornerRadius: CGFloat = 0, _ content: V) -> NSView {
    let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: Layout.size))
    glass.material = .popover; glass.blendingMode = .behindWindow; glass.state = .active
    if cornerRadius > 0 {
        let side = cornerRadius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            NSBezierPath(roundedRect: r, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        mask.resizingMode = .stretch
        glass.maskImage = mask
    }
    let host = NSHostingView(rootView: content.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .circular)).ignoresSafeArea())
    host.sizingOptions = []
    host.frame = glass.bounds; host.autoresizingMask = [.width, .height]
    glass.addSubview(host)
    return glass
}
