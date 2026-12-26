import SwiftUI

@main
struct BambuLightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The windows are made in AppKit. A scene is still required, and brings the Edit menu that makes ⌘V work.
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) {} }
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
