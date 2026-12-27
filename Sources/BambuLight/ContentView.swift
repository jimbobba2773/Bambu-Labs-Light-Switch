import SwiftUI

/// The app's pages, which slide over each other. The popover has a fixed size; the desktop window can be resized.
struct ContentView: View {
    enum Page { case home, settings, setup, whatsNew }

    @EnvironmentObject var p: Printer
    @Environment(\.isDesktopWindow) private var isDesktopWindow
    @State private var page: Page?
    @AppStorage("lastSeenVersion") private var lastSeenVersion = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(page: Page? = nil) { _page = State(initialValue: page) }

    /// Setup stays up until the user connects: the printer already counts as configured once the first character of
    /// the access code is typed.
    private var current: Page { page ?? (p.isConfigured ? .home : .setup) }

    var body: some View {
        ZStack {
            // Home stays alive underneath, so the 3D scene doesn't reload when a page closes.
            if p.isConfigured {
                HomeView(active: current == .home, open: go)
                    .opacity(current == .home ? 1 : 0)
                    .allowsHitTesting(current == .home)
                    .accessibilityHidden(current != .home)
            }
            switch current {
            case .home: EmptyView()
            case .settings: SettingsView(open: go).frame(maxWidth: Layout.controlsWidth).transition(slide)
            case .setup: SetupView(done: { go(.home) }).frame(maxWidth: Layout.controlsWidth).transition(slide)
            case .whatsNew: WhatsNewView(done: { go(p.isConfigured ? .home : .setup) }).frame(maxWidth: Layout.controlsWidth).transition(slide)
            }
        }
        .frame(width: isDesktopWindow ? nil : Layout.width, height: isDesktopWindow ? nil : p.popoverSize.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowDragArea())
        .clipped()
        .onAppear {
            guard page == nil else { return }
            page = p.isConfigured ? (WhatsNew.shouldShow(lastSeen: lastSeenVersion) ? .whatsNew : .home) : .setup
            lastSeenVersion = WhatsNew.currentVersion ?? lastSeenVersion
        }
        .onChange(of: p.isConfigured) { configured in
            if !configured && current == .home { go(.setup) }     // for example, the cloud session expired
        }
    }

    private var slide: AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 24)) }

    private func go(_ to: Page) {
        withAnimation(.easeOut(duration: 0.22)) { page = to }
    }
}
