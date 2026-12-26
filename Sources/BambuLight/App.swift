import SwiftUI

@main
struct BambuLightApp: App {
    @StateObject private var printer = Printer()

    var body: some Scene {
        MenuBarExtra {
            ContentView().environmentObject(printer)
        } label: {
            MenuBarLabel(p: printer)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Printer glyph showing the light state, plus the print percentage when that is turned on in settings.
struct MenuBarLabel: View {
    @ObservedObject var p: Printer

    var body: some View {
        Image(nsImage: MenuBarIcon.image(!p.connected ? .disconnected : p.lightOn ? .on : .off))
            .accessibilityLabel(!p.connected ? "Bambu Light, printer not connected" : "Bambu Light, light \(p.lightOn ? "on" : "off")")
        if p.menuBarProgress, p.connected, p.phase.isActive, let v = p.progress { Text("\(v)%") }
    }
}
