import SwiftUI

enum Layout {
    static let width: CGFloat = 360
    /// Every page has the same height, so switching pages never resizes the popover. The desktop window starts at this
    /// size and can grow.
    static let height: CGFloat = 620
    static var size: CGSize { CGSize(width: width, height: height) }
    /// Smallest desktop window with the details minimised.
    static let compactMinimum = CGSize(width: 320, height: 340)
    /// Largest height the printer is drawn at in the standard width; taller would push it past the sides.
    static let sceneHeight: CGFloat = 338
    static func sceneHeight(in size: CGSize) -> CGFloat { min(size.height, size.width * sceneHeight / width) }
    /// The controls stop growing here, so they stay readable in a wide window.
    static let controlsWidth: CGFloat = 560
    static let margin: CGFloat = 14
    static let corner: CGFloat = 18
}

extension Color {
    static let lamp = Color(red: 1.0, green: 0.78, blue: 0.32)
    static let heat = Color(red: 1.0, green: 0.45, blue: 0.20)
    static let brand = Color(red: 0.02, green: 0.66, blue: 0.40)
}

extension View {
    /// Liquid Glass on macOS 26 and later, a material on earlier versions. For controls that float over content.
    @ViewBuilder func glass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            materialBackground(in: shape)
        }
        #else
        materialBackground(in: shape)
        #endif
    }

    private func materialBackground<S: Shape>(in shape: S) -> some View {
        background(shape.fill(.regularMaterial)).overlay(shape.stroke(.primary.opacity(0.10), lineWidth: 0.5))
    }

    /// Quiet filled card for content that sits directly on the popover.
    func card(padding: CGFloat = 12) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: Layout.corner, style: .continuous).fill(.primary.opacity(0.06)))
    }
}

/// Main action button: glass on macOS 26 and later, the standard prominent style before that.
struct PrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        let label = Text(title).fontWeight(.semibold).frame(maxWidth: .infinity)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Button(action: action) { label }.buttonStyle(.glassProminent).controlSize(.extraLarge).tint(.brand)
        } else {
            Button(action: action) { label }.buttonStyle(.borderedProminent).controlSize(.large).tint(.brand)
        }
        #else
        Button(action: action) { label }.buttonStyle(.borderedProminent).controlSize(.large).tint(.brand)
        #endif
    }
}

/// Dips slightly while pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Round icon button for the toolbar over the printer.
struct ToolbarIcon: View {
    let name: String
    var active = false

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(active ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.primary))
            .frame(width: 32, height: 30)
            .contentShape(Rectangle())
    }
}

/// Small capsule button for use inside a card.
struct CardButtonStyle: ButtonStyle {
    var fill: Color?
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            .foregroundStyle(fill == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(fill.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary.opacity(0.10))))
            .contentShape(Capsule())
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}
