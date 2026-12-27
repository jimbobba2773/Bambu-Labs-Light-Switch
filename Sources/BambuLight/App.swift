import AppKit

/// A plain AppKit app: SwiftUI's `App` needs a scene, and the only one that fits (`Settings`) lets macOS open an empty
/// settings window by itself.
@main
enum BambuLightApp {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = mainMenu()
        app.run()
    }

    /// Never visible for a menu bar app, but it is what makes ⌘C, ⌘V and ⌘W work.
    @MainActor static func mainMenu() -> NSMenu {
        func menu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let m = NSMenu(title: title)
            for (name, action, key) in items { m.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = m
            return holder
        }
        let main = NSMenu()
        main.addItem(menu("Bambu Light", [("Quit Bambu Light", #selector(NSApplication.terminate(_:)), "q")]))
        main.addItem(menu("Edit", [
            ("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))
        main.addItem(menu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")]))
        return main
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let printer = Printer(), desktop = DesktopWindow(printer: printer)
        menuBar = MenuBarController(printer: printer, desktop: desktop)
        desktop.restore()
    }

    /// Opening the app again while it runs shows its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        menuBar?.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
