import SwiftUI

/// Release highlights shown in the app after an update. Add an entry for every user-facing version;
/// a unit test checks that the newest CHANGELOG version has one.
struct WhatsNew {
    struct Item { let icon: String; let title: String; let detail: String }
    let version: String
    let items: [Item]

    static let releases: [WhatsNew] = [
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
        let release = WhatsNew.entry(for: WhatsNew.currentVersion) ?? WhatsNew.releases[0]
        VStack(alignment: .leading, spacing: 0) {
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
            Spacer()
            PrimaryButton(title: "Continue", action: done).keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 26).padding(.bottom, 22)
    }
}
