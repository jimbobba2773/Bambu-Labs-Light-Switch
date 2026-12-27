import SwiftUI

/// Release highlights shown in the app after an update. Add an entry for every user-facing version;
/// a unit test checks that the newest CHANGELOG version has one.
struct WhatsNew {
    struct Item { let icon: String; let title: String; let detail: String }
    let version: String
    let items: [Item]

    static let releases: [WhatsNew] = [
        WhatsNew(version: "2.6.0", items: [
            Item(icon: "circle.grid.2x1.fill", title: "See what’s in your AMS", detail: "Every slot shows its colour, filament and, for Bambu spools, how much is left. The one in use is outlined. Turn it off in Settings if you don’t need it."),
        ]),
        WhatsNew(version: "2.5.0", items: [
            Item(icon: "rectangle.righthalf.inset.filled", title: "Side by side", detail: "Stretch the desktop window wide and the controls move to the right of the printer or camera. Both grow with the window."),
            Item(icon: "xmark.rectangle", title: "No more empty window", detail: "An empty “Bambu Light Settings” window could open by itself. It’s gone."),
        ]),
        WhatsNew(version: "2.4.0", items: [
            Item(icon: "arrow.up.left.and.arrow.down.right", title: "Make it bigger", detail: "Pin the window to your desktop, then drag any edge or corner. The printer or camera grows to fill it."),
            Item(icon: "rectangle.bottomthird.inset.filled", title: "Minimise the details", detail: "In the desktop window, shrink everything under the picture to one line with the light, progress, time left and temperatures."),
        ]),
        WhatsNew(version: "2.3.0", items: [
            Item(icon: "cube.fill", title: "Your own model with Bambu Cloud", detail: "The 3D view now shows what you’re really printing when you’re signed in to Bambu Cloud, as long as your Mac is on the same network as the printer."),
        ]),
        WhatsNew(version: "2.2.0", items: [
            Item(icon: "video.fill", title: "Camera as your main picture", detail: "Click the camera button, or pick Live camera in Settings, to see the real printer instead of the 3D one. It stays that way until you switch back."),
            Item(icon: "arrow.clockwise", title: "A steadier picture", detail: "The camera reconnects by itself, and says so when the picture isn’t live."),
        ]),
        WhatsNew(version: "2.1.0", items: [
            Item(icon: "pin.fill", title: "Keep it on your desktop", detail: "Click the pin, or drag the window off the menu bar. Move it anywhere, and close it when you’re done."),
            Item(icon: "cursorarrow.click.2", title: "Right-click for the light", detail: "Right-click the menu bar icon to turn the light on or off without opening anything."),
            Item(icon: "playpause.fill", title: "Pause, continue or stop", detail: "Control the running print from its card. Stopping asks first."),
            Item(icon: "speedometer", title: "Change the print speed", detail: "While a print is running, click the speed on its card to pick Silent, Standard, Sport or Ludicrous."),
        ]),
        WhatsNew(version: "2.0.0", items: [
            Item(icon: "lightbulb.fill", title: "A proper light switch", detail: "The light is now the biggest control in the app. Click anywhere on it."),
            Item(icon: "cube.fill", title: "Watch your model grow", detail: "On your local network, the model you’re printing builds up layer by layer in 3D. Drag to turn the printer."),
            Item(icon: "chart.bar.fill", title: "More about your print", detail: "See the file name, layer, time left and when it will finish."),
            Item(icon: "slider.horizontal.3", title: "Choose your readings", detail: "AMS humidity joins the temperatures. Pick which ones show in the new, tidier settings."),
        ]),
    ]

    static var currentVersion: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }
    static func entry(for version: String?) -> WhatsNew? { releases.first { $0.version == version } }

    static func shouldShow(lastSeen: String, current: String? = currentVersion) -> Bool {
        current != lastSeen && entry(for: current) != nil
    }
}

struct WhatsNewView: View {
    let done: () -> Void

    var body: some View {
        // Scrolls when the desktop window is small.
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }
        }
    }

    private var page: some View {
        let release = WhatsNew.entry(for: WhatsNew.currentVersion) ?? WhatsNew.releases[0]
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What’s New").font(.system(size: 26, weight: .bold))
                Text("Bambu Light \(release.version)").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .padding(.top, 36).padding(.bottom, 30)
            VStack(alignment: .leading, spacing: 24) {
                ForEach(release.items, id: \.title) { item in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: item.icon).font(.system(size: 21)).foregroundStyle(Color.brand).frame(width: 32)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.system(size: 14, weight: .semibold))
                            Text(item.detail).font(.system(size: 13)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 24)
            PrimaryButton(title: "Continue", action: done).keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 26).padding(.bottom, 22)
    }
}
