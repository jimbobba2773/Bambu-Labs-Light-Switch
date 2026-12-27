import SwiftUI
import SceneKit

/// SceneKit view that stops animating while its window is hidden, so a closed popover costs nothing.
final class StageSCNView: SCNView {
    var onShow: (() -> Void)?
    private var wasRunning = false
    var wantsMotion = true { didSet { refresh() } }
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = window.map { w in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                self?.refresh()
            }
        }
        refresh()
    }

    private func refresh() {
        let running = wantsMotion && window?.occlusionState.contains(.visible) == true
        scene?.isPaused = !running
        if running && !wasRunning { onShow?() }
        wasRunning = running
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override var mouseDownCanMoveWindow: Bool { false }
    // SwiftUI handles the drag.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct SceneContainer: NSViewRepresentable {
    var model: PrinterModel
    var state: PrinterRig.State
    var shape: PrintShape?
    var active: Bool
    var turn: CGFloat
    var dragging: Bool
    var replays = false

    final class Coordinator {
        let rig: PrinterRig
        var turn: CGFloat = 0
        init(model: PrinterModel) { rig = PrinterRig(model: model) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> StageSCNView {
        let v = StageSCNView(frame: .zero)
        v.scene = context.coordinator.rig.scene
        v.pointOfView = context.coordinator.rig.camera
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.preferredFramesPerSecond = 30       // the desktop window can stay open for hours
        v.setAccessibilityElement(false)
        context.coordinator.rig.replays = replays
        context.coordinator.rig.update(state, animated: false)
        context.coordinator.rig.setShape(shape)
        v.onShow = { [weak rig = context.coordinator.rig] in rig?.replay() }
        return v
    }

    func updateNSView(_ v: StageSCNView, context: Context) {
        let c = context.coordinator
        c.rig.replays = replays
        c.rig.update(state)
        c.rig.setShape(shape)
        if c.turn != turn { c.rig.turn(turn, settle: !dragging); c.turn = turn }
        v.wantsMotion = active
        v.needsDisplay = true
    }
}

/// The printer on its stage. The backdrop warms up when the light is on, and dragging turns the printer.
struct PrinterStage: View {
    @EnvironmentObject var p: Printer
    @AppStorage("flatView") private var flatView = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var active = true
    /// The details sit to the right instead of below.
    var wide = false
    @ObservedObject var loader: PrintShapeLoader
    @State private var drag: CGFloat = 0
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { g in stage(height: Layout.sceneHeight(in: g.size)) }
            .saturation(p.connected ? 1 : 0.25)
            .opacity(p.connected ? 1 : 0.75)
            .animation(.easeInOut(duration: 0.4), value: p.connected)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(p.model.name), light \(lit ? "on" : "off")")
    }

    private func stage(height: CGFloat) -> some View {
        ZStack {
            StageBackdrop(lit: lit, flat: flatView, scale: height / Layout.sceneHeight, fade: wide ? .trailing : .bottom)
            if flatView {
                PrinterFlatView().padding(.top, 52).padding(.bottom, 26)
            } else {
                SceneContainer(model: p.model, state: rigState, shape: hasPart ? loader.shape : nil, active: active, turn: drag, dragging: dragging, replays: !reduceMotion)
                    .id(p.model)     // rebuild the scene when the model changes
                    .frame(maxHeight: height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4)
                        .updating($dragging) { _, s, _ in s = true }
                        .onChanged { drag = Self.softened($0.translation.width) })
                    .onChange(of: dragging) { if !$0 { drag = 0 } }     // also covers a cancelled drag
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hasPart: Bool { p.phase.isActive || p.phase == .finished }
    private var lit: Bool { p.lightOn && p.connected }

    /// Drag distance to an angle that eases off towards about 40°.
    static func softened(_ x: CGFloat) -> CGFloat { 0.7 * tanh(x / 200) }

    private var rigState: PrinterRig.State {
        var s = PrinterRig.State()
        s.lightOn = lit
        s.nozzleHeat = min(max(((p.nozzle ?? 0) - 40) / 160, 0), 1)
        s.bedHeat = min(max(((p.bed ?? 0) - 35) / 70, 0), 1)
        if p.phase.isActive { s.progress = p.builtFraction }
        if p.phase == .finished { s.progress = 1 }
        s.moving = p.phase == .printing && p.connected && !reduceMotion
        if let c = p.filament.rgb { s.filament = SIMD3(c.r, c.g, c.b) }
        return s
    }
}

struct StageBackdrop: View {
    let lit: Bool
    var flat = false
    var scale: CGFloat = 1
    var fade: UnitPoint = .bottom
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(red: 0.10, green: 0.11, blue: 0.14), Color(red: 0.17, green: 0.18, blue: 0.21)]
                                        : [Color(red: 0.80, green: 0.83, blue: 0.88), Color(red: 0.93, green: 0.94, blue: 0.96)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.lamp.opacity(dark ? 0.42 : 0.75), Color.lamp.opacity(dark ? 0.12 : 0.25), .clear],
                           center: UnitPoint(x: 0.46, y: 0.55), startRadius: 10, endRadius: 230 * scale)
                .opacity(lit ? 1 : 0)
            if !flat {
                // Light falling on the floor in front of the door. An overlay, so its size never pushes the stage around.
                Color.clear.overlay {
                    Ellipse()
                        .fill(RadialGradient(colors: [Color(red: 1, green: 0.88, blue: 0.66).opacity(dark ? 0.55 : 0.9), .clear], center: .center, startRadius: 0, endRadius: 130))
                        .scaleEffect(y: 0.32).frame(width: 300, height: 260).offset(x: -34, y: 118)
                        .scaleEffect(scale)
                }
                .opacity(lit ? 1 : 0)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: lit)
        // Melts into the popover instead of ending at a hard edge
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                             startPoint: fade == .bottom ? .top : .leading, endPoint: fade))
    }
}
