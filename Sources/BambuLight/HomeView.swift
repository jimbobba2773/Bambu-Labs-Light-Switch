import SwiftUI
import ServiceManagement

/// Main page: the printer, the light, temperatures and the current print.
struct HomeView: View {
    @EnvironmentObject var p: Printer
    let active: Bool
    let open: (ContentView.Page) -> Void
    /// The camera takes the printer's place until it is switched back, also after a restart.
    @AppStorage("cameraView") private var cameraView = false
    @EnvironmentObject var desktop: DesktopWindow
    @Environment(\.isDesktopWindow) private var isDesktopWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var loader = PrintShapeLoader()
    @AppStorage("askedLaunchAtLogin") private var askedLaunchAtLogin = false

    var body: some View {
        GeometryReader { g in page(g.size) }
            .task(id: p.printFileJob) { if p.connected { loader.load(p.printFileJob) { try await p.localTarget() } } }     // keep the shape through a dropped connection
    }

    /// Only the desktop window can be minimised.
    private var compact: Bool { isDesktopWindow && desktop.compact }

    /// The picture with the details underneath, or beside it in a wide window. Both are placed by hand in one layout, so
    /// the scene and the camera carry on when the arrangement changes.
    private func page(_ size: CGSize) -> some View {
        let wide = isDesktopWindow && !compact && Layout.isWide(size)
        let side = wide ? Layout.sideWidth(in: size.width) : 0
        let below = compact ? StatusLine.height : wide ? 0 : detailsHeight
        let picture = CGSize(width: max(0, size.width - side), height: max(0, size.height - below))
        return ZStack(alignment: .topLeading) {
            ZStack {
                PrinterStage(active: active && !showCamera, wide: wide, loader: loader)
                if showCamera { CameraView(active: active).transition(.opacity) }
            }
            .frame(width: picture.width, height: picture.height)
            .overlay(alignment: .bottomTrailing) { modelNote }
            .overlay(alignment: .bottom) { connectionBanner }

            if compact {
                StatusLine { setCompact(false, size) }
                    .frame(width: size.width).offset(y: picture.height)
            } else {
                let room = max(0, size.height - Layout.headerHeight)
                let scale = wide ? Layout.sideScale(side: side, height: room, details: detailsHeight) : 1
                details
                    .frame(width: wide ? side / scale : size.width)
                    .scaleEffect(scale)
                    .frame(width: wide ? side : size.width, height: wide ? room : below, alignment: wide ? .center : .bottom)
                    .offset(x: wide ? picture.width : 0, y: wide ? Layout.headerHeight : picture.height)
            }
            header(size).frame(width: size.width)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private var details: some View {
        VStack(spacing: 10) {
            LightControl()
            if !p.readings.isEmpty { ReadingsRow() }
            if p.amsHeight > 0 { AMSCard() }
            if askedLaunchAtLogin || p.phase.isActive || SMAppService.mainApp.status == .enabled {
                JobCard()
            } else {
                LaunchPrompt(asked: $askedLaunchAtLogin)
            }
        }
        .padding(.horizontal, Layout.margin)
        .padding(.bottom, Layout.margin)
        .frame(maxWidth: Layout.controlsWidth)
    }

    private func setCompact(_ on: Bool, _ size: CGSize) {
        // A wide window keeps its size: the details come and go beside the picture.
        desktop.setCompact(on, difference: Layout.isWide(size) ? 0 : detailsHeight - StatusLine.height, animated: !reduceMotion)
    }

    private var showCamera: Bool { cameraView && p.hasCamera }

    /// What the controls need; the picture gets the rest.
    private var detailsHeight: CGFloat {
        let readings = p.readings.isEmpty ? 0 : ReadingsRow.height + 10
        let ams = p.amsHeight > 0 ? p.amsHeight + 10 : 0
        return Layout.margin + 78 + readings + ams + (p.phase.isActive ? JobCard.activeHeight : JobCard.height)
    }

    // MARK: Header

    private func header(_ size: CGSize) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.displayName).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.system(size: 12, weight: .medium)).opacity(0.75)
                }
            }
            .foregroundStyle(showCamera ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .shadow(color: showCamera ? .black.opacity(0.6) : .clear, radius: 3)
            .accessibilityElement(children: .combine)
            .allowsHitTesting(false)
            Spacer()
            toolbar(size)
        }
        .padding(.leading, isDesktopWindow ? 40 : 18).padding(.trailing, 12).padding(.top, 13)      // clear of the close button
        .padding(.bottom, 8)
        .background(WindowDragArea())
    }

    private func toolbar(_ size: CGSize) -> some View {
        HStack(spacing: 0) {
            if p.hasCamera {
                Button { withAnimation(.easeInOut(duration: 0.25)) { cameraView.toggle() } } label: {
                    ToolbarIcon(name: showCamera ? "video.fill" : "video", active: showCamera)
                }
                .help(showCamera ? "Show the printer drawing" : "Show the camera")
                .accessibilityLabel(showCamera ? "Show the printer drawing" : "Show the camera")
            }
            if isDesktopWindow {
                Button { setCompact(!compact, size) } label: { ToolbarIcon(name: compact ? "rectangle.bottomthird.inset.filled" : "rectangle.bottomhalf.inset.filled", active: compact) }
                    .help(compact ? "Show the details" : "Minimise the details")
                    .accessibilityLabel(compact ? "Show the details" : "Minimise the details")
            }
            Button { desktop.toggle() } label: { ToolbarIcon(name: desktop.isOpen ? "pin.fill" : "pin", active: desktop.isOpen) }
                .help(desktop.isOpen ? "Close the desktop window" : "Keep on the desktop")
                .accessibilityLabel(desktop.isOpen ? "Close the desktop window" : "Keep on the desktop")
            Button { open(.settings) } label: { ToolbarIcon(name: "gearshape") }
                .keyboardShortcut(",")
                .help("Settings")
                .accessibilityLabel("Settings")
            Button { NSApplication.shared.terminate(nil) } label: { ToolbarIcon(name: "power") }
                .keyboardShortcut("q")
                .help("Quit Bambu Light")
                .accessibilityLabel("Quit Bambu Light")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .glass(in: Capsule())
        .disabled(!active)
    }

    private var statusText: String {
        switch p.health {
        case .ok: p.phase.label
        case .busy: "Connecting…"
        case .offline: "Offline"
        case .error: "Needs attention"
        case .idle: "Not set up"
        }
    }

    private var statusColor: Color {
        switch p.health {
        case .ok: p.phase == .failed ? .red : p.phase == .paused ? .orange : .green
        case .busy, .offline: .orange
        case .error: .red
        case .idle: .gray
        }
    }

    /// Says when the shape on the plate isn't the real one.
    @ViewBuilder private var modelNote: some View {
        if p.connected, !showCamera, p.phase == .printing || p.phase == .paused {
            switch loader.state {
            case .loading: noteChip("Loading model…", help: "Reading the print file from the printer")
            case .unavailable(let why): noteChip("Example shape", help: why)
            default: EmptyView()
            }
        }
    }

    private func noteChip(_ text: String, help: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .glass(in: Capsule())
            .padding(12)
            .help(help)
    }

    // MARK: Connection trouble

    /// Says what is wrong in words, with the one action that helps.
    @ViewBuilder private var connectionBanner: some View {
        if p.health == .offline || p.health == .error {
            HStack(spacing: 10) {
                Image(systemName: p.health == .error ? "exclamationmark.triangle.fill" : "wifi.slash")
                    .foregroundStyle(p.health == .error ? .red : .orange)
                Text(p.health == .offline ? "Can’t reach the printer. \(p.status)" : p.status)
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(p.health == .error ? "Settings" : "Retry") {
                    if p.health == .error { open(.settings) } else { p.connect() }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, Layout.margin).padding(.bottom, 12)
            .transition(.opacity)
        }
    }
}

/// The details minimised to one line: the light, the print and the temperatures.
struct StatusLine: View {
    @EnvironmentObject var p: Printer
    let expand: () -> Void
    static let height: CGFloat = 50

    var body: some View {
        let on = p.lightOn && p.connected
        HStack(spacing: 10) {
            Button { p.setLight(!p.lightOn) } label: {
                Image(systemName: on ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(on ? AnyShapeStyle(.black.opacity(0.85)) : AnyShapeStyle(.primary))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(on ? AnyShapeStyle(Color.lamp) : AnyShapeStyle(.primary.opacity(0.10))))
                    .contentShape(Circle())
            }
            .disabled(!p.connected)
            .help(on ? "Turn the light off" : "Turn the light on")
            .accessibilityLabel(on ? "Light on" : "Light off")

            // Drops the least important parts first when the window is narrow.
            ViewThatFits(in: .horizontal) {
                line(finish: true, icons: true)
                line(finish: false, icons: true)
                line(finish: false, icons: false)
                line(finish: false, readings: false)
            }
            .frame(maxWidth: .infinity)
            .opacity(p.connected ? 1 : 0.45)

            Button(action: expand) {
                Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 28, height: 32).contentShape(Rectangle())
            }
            .help("Show the details").accessibilityLabel("Show the details")
        }
        .buttonStyle(.plain)
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: Self.height)
        .overlay(alignment: .top) { if p.phase.isActive { bar } }
    }

    private var percent: Int { min(max(p.progress ?? 0, 0), 100) }

    private var bar: some View {
        GeometryReader { g in
            Rectangle().fill(.primary.opacity(0.10))
            Rectangle().fill(p.phase == .paused ? Color.orange : Color.brand).frame(width: g.size.width * CGFloat(percent) / 100)
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func line(finish: Bool, readings: Bool = true, icons: Bool = false) -> some View {
        HStack(spacing: 8) {
            if p.phase.isActive { Text("\(percent)%").font(.system(size: 15, weight: .semibold, design: .rounded)) }
            Text(summary(finish: finish)).font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.phase.isActive ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: readings, vertical: true)
            Spacer(minLength: 6)
            if readings {
                HStack(spacing: 9) { ForEach(p.readings, id: \.self) { reading($0, icons) } }
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
            }
        }
        .monospacedDigit().lineLimit(1)
        .help(p.phase.isActive ? p.jobName : "")
        .accessibilityElement(children: .combine)
    }

    private func summary(finish: Bool) -> String {
        guard p.phase.isActive else {
            return !p.connected ? "Not connected" : p.phase == .finished ? "Print finished" : p.phase == .failed ? "Print stopped" : "Nothing printing"
        }
        guard let m = p.remainingMinutes, m > 0 else { return p.phase.label }
        let left = "\(durationText(minutes: m)) left"
        if p.phase == .paused { return "Paused · \(left)" }
        return finish ? left + " · done \(Date().addingTimeInterval(Double(m) * 60).formatted(date: .omitted, time: .shortened))" : left
    }

    @ViewBuilder private func reading(_ r: Printer.Reading, _ icons: Bool) -> some View {
        switch r {
        case .nozzle: temperature("Nozzle", icons ? "flame" : nil, p.nozzle)
        case .bed: temperature("Bed", icons ? "square.bottomhalf.filled" : nil, p.bed)
        case .chamber: temperature("Chamber", icons ? "cube" : nil, p.chamber)
        case .humidity:
            if let u = p.humidity.wettest {
                pair(icons ? "humidity" : nil, u.level.letter).help("AMS humidity").accessibilityLabel("AMS humidity level \(u.level.letter)")
            }
        }
    }

    private func temperature(_ name: String, _ icon: String?, _ value: Double?) -> some View {
        pair(icon, value.map { "\(Int($0.rounded()))°" } ?? "–").help(name).accessibilityLabel(spokenTemp(name, value, nil))
    }

    private func pair(_ icon: String?, _ text: String) -> some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.system(size: 10)).foregroundStyle(.secondary) }
            Text(text)
        }
        .fixedSize()
    }
}

/// The app's main control: the whole tile switches the light.
struct LightControl: View {
    @EnvironmentObject var p: Printer

    var body: some View {
        let on = p.lightOn && p.connected
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button { p.setLight(!p.lightOn) } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(on ? Color(red: 0.75, green: 0.42, blue: 0) : .primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(on ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.primary.opacity(0.09))))
                VStack(alignment: .leading, spacing: 1) {
                    Text(on ? "Light on" : "Light off").font(.system(size: 15, weight: .semibold))
                    Text(detail).font(.system(size: 11.5)).opacity(0.65)
                }
                Spacer()
                Capsule().fill(on ? Color.black.opacity(0.75) : Color.primary.opacity(0.16))
                    .frame(width: 46, height: 27)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(.white).padding(3).shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                    }
            }
            .foregroundStyle(on ? AnyShapeStyle(.black.opacity(0.88)) : AnyShapeStyle(.primary))
            .padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 10)
            .background {
                ZStack {
                    shape.fill(.primary.opacity(0.06))
                    shape.fill(LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.55), .lamp], startPoint: .top, endPoint: .bottom))
                        .opacity(on ? 1 : 0)
                        .shadow(color: Color.lamp.opacity(on ? 0.45 : 0), radius: 14)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .disabled(!p.connected)
        .opacity(p.connected ? 1 : 0.55)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: on)
        .help(on ? "Turn the light off" : "Turn the light on")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.model.isOpenFrame ? "Work light" : "Chamber light")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint(detail)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if p.connected { p.setLight(!p.lightOn) } }
    }

    private var detail: String {
        if !p.connected { return "Available once connected" }
        if p.scheduleEnabled, p.scheduleOn != p.scheduleOff {
            let next = LightSchedule.shouldBeOn(minute: LightSchedule.minuteOfDay(Date()), on: p.scheduleOn, off: p.scheduleOff) == true
            let at = LightSchedule.date(forMinute: next ? p.scheduleOff : p.scheduleOn).formatted(date: .omitted, time: .shortened)
            return next ? "Scheduled off at \(at)" : "Scheduled on at \(at)"
        }
        return p.lightHotkey ? "⌃⌥L from any app" : (p.model.isOpenFrame ? "Work light" : "Chamber light")
    }
}

/// The readings chosen in settings.
struct ReadingsRow: View {
    @EnvironmentObject var p: Printer
    static let height: CGFloat = 72

    var body: some View {
        let shown = p.readings
        let compact = shown.count > 3
        HStack(spacing: compact ? 8 : 10) {
            ForEach(shown, id: \.self) { r in
                switch r {
                case .nozzle: TemperatureTile(name: "Nozzle", value: p.nozzle, target: p.nozzleTarget, range: 20...300, compact: compact)
                case .bed: TemperatureTile(name: "Bed", value: p.bed, target: p.bedTarget, range: 20...110, compact: compact)
                case .chamber: TemperatureTile(name: "Chamber", value: p.chamber, target: nil, range: 20...65, compact: compact)
                case .humidity: if let u = p.humidity.wettest { HumidityTile(unit: u, all: p.humidity.units, compact: compact) }
                }
            }
        }
        .opacity(p.connected ? 1 : 0.45)
    }
}

/// AMS humidity level, A (driest) to E (wettest). With several units it shows the wettest one.
struct HumidityTile: View {
    let unit: HumidityTracker.Unit
    let all: [HumidityTracker.Unit]
    let compact: Bool

    private var color: Color { unit.level <= .b ? .green : unit.level == .c ? .orange : .red }
    private var detail: String? { all.count > 1 ? unit.name : unit.percent.map { "\($0)%" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(compact ? "AMS" : "AMS humidity").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(unit.level.letter).font(.system(size: 20, weight: .semibold, design: .rounded))
                if let detail, !compact { Text(detail).font(.system(size: 11.5, design: .rounded)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            HStack(spacing: 2.5) {
                ForEach(1...5, id: \.self) { i in
                    Capsule().fill(i <= unit.level.rawValue ? AnyShapeStyle(color) : AnyShapeStyle(.primary.opacity(0.10)))
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ReadingsRow.height - 22)
        .card(padding: 11)
        .help(all.map { "\($0.name): \($0.level.letter)\($0.percent.map { ", \($0)%" } ?? ""). \($0.level.meaning)." }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(unit.name) humidity")
        .accessibilityValue("Level \(unit.level.letter). \(unit.level.meaning)")
    }
}

/// Current temperature with a bar towards the target, or across the usual range when there is none.
struct TemperatureTile: View {
    let name: String
    let value: Double?
    let target: Double?
    let range: ClosedRange<Double>
    var compact = false

    private var goal: Double? { target.flatMap { $0 > 0 ? $0 : nil } }
    private var fraction: Double {
        guard let value else { return 0 }
        let top = goal ?? range.upperBound
        return min(max((value - range.lowerBound) / max(top - range.lowerBound, 1), 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { "\(Int($0.rounded()))°" } ?? "–")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                if let goal, !compact { Text("/\(Int(goal.rounded()))°").font(.system(size: 11.5, design: .rounded)).foregroundStyle(.secondary) }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            GeometryReader { g in
                Capsule().fill(.primary.opacity(0.10))
                Capsule().fill(goal == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(LinearGradient(colors: [.lamp, .heat], startPoint: .leading, endPoint: .trailing)))
                    .frame(width: max(4, g.size.width * fraction))
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ReadingsRow.height - 22)
        .card(padding: 11)
        .animation(.easeOut(duration: 0.4), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenTemp(name, value, target))
    }
}

struct JobCard: View {
    @EnvironmentObject var p: Printer
    static let height: CGFloat = 84
    static let activeHeight: CGFloat = 122
    @State private var confirmingStop = false

    var body: some View {
        Group {
            if p.phase.isActive { progress }
            else {
                switch p.phase {
                case .finished: message("checkmark.circle.fill", .green, "Print finished", p.jobName.isEmpty ? "Ready to take off the plate." : p.jobName)
                case .failed: message("xmark.octagon.fill", .red, "Print stopped", p.jobName.isEmpty ? "Check the printer’s screen for details." : p.jobName)
                default: message("cube", .secondary, "Nothing printing", "Progress and time left show here.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: (p.phase.isActive ? Self.activeHeight : Self.height) - 24)
        .card()
        .opacity(p.connected ? 1 : 0.45)
        .onChange(of: p.phase) { _ in confirmingStop = false }
    }

    private var progress: some View {
        let value = min(max(p.progress ?? 0, 0), 100)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(p.jobName.isEmpty ? "Current print" : p.jobName)
                    .font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help(p.jobName)
                Spacer(minLength: 8)
                Text("\(value)%").font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
            }
            GeometryReader { g in
                Capsule().fill(.primary.opacity(0.10))
                Capsule().fill(p.phase == .paused ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Color.brand.gradient))
                    .frame(width: max(6, g.size.width * CGFloat(value) / 100))
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            HStack {
                if let problem {
                    Text(problem).foregroundStyle(.red).minimumScaleFactor(0.85)
                } else {
                    Text(layerText)
                    Spacer()
                    Text(timeText)
                }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            controls
        }
        .animation(.easeOut(duration: 0.5), value: value)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(p.phase.label) \(p.jobName)")
    }

    private var problem: String? {
        p.control.refused?.refusal ?? (p.speed.refused ? "Speed not changed. The printer may need Developer Mode." : nil)
    }

    /// Pause or continue, stop, and speed. Stopping asks first, in place, because it can't be undone.
    private var controls: some View {
        HStack(spacing: 8) {
            if confirmingStop {
                Text("Stop for good?").font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
                Button("Keep going") { confirmingStop = false }.buttonStyle(CardButtonStyle())
                Button("Stop print") { confirmingStop = false; p.control(.stop) }.buttonStyle(CardButtonStyle(fill: .red))
            } else if let c = p.control.pending {
                ProgressView().controlSize(.small)
                Text(c.progress).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                if p.phase == .paused {
                    Button { p.control(.resume) } label: { Label("Continue", systemImage: "play.fill") }
                        .buttonStyle(CardButtonStyle(fill: .brand)).disabled(!p.canSend(.resume))
                } else {
                    Button { p.control(.pause) } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(CardButtonStyle()).disabled(!p.canSend(.pause))
                }
                Button { confirmingStop = true } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(CardButtonStyle()).disabled(!p.canSend(.stop))
                Spacer(minLength: 0)
                if p.canChangeSpeed { SpeedMenu() }
            }
        }
        .frame(height: 28)
        .task(id: confirmingStop) {
            guard confirmingStop else { return }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { confirmingStop = false }
        }
    }

    private var layerText: String {
        if p.phase != .printing { return p.phase.label }
        if let l = p.layer, let n = p.layerCount, n > 0 { return "Layer \(l) of \(n)" }
        return p.phase.label
    }

    private var timeText: String {
        guard let m = p.remainingMinutes, m > 0 else { return "" }
        if p.phase == .paused { return "\(durationText(minutes: m)) left" }
        let end = Date().addingTimeInterval(Double(m) * 60).formatted(date: .omitted, time: .shortened)
        return "\(durationText(minutes: m)) left · done \(end)"
    }

    private func message(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 24)).foregroundStyle(color).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Current speed mode; click to change it.
struct SpeedMenu: View {
    @EnvironmentObject var p: Printer

    var body: some View {
        let shown = p.speed.shown ?? .standard
        Menu {
            Picker("Print speed", selection: Binding(get: { shown }, set: { p.setSpeed($0) })) {
                ForEach(PrintSpeed.allCases) { Text("\($0.name) (\($0.percent)%)").tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "speedometer").font(.system(size: 11))
                Text(shown.name).font(.system(size: 12.5, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(.primary.opacity(0.10)))
            .opacity(p.speed.pending == nil ? 1 : 0.55)      // waiting for the printer
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help("Print speed")
        .accessibilityLabel("Print speed")
        .accessibilityValue(shown.name)
    }
}

/// One-time offer, shown in the print card's place until answered.
struct LaunchPrompt: View {
    @Binding var asked: Bool
    @State private var error: String?

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Open at login?").font(.system(size: 13.5, weight: .semibold))
                Text(error ?? "Keeps the light and shortcut ready.")
                    .font(.system(size: 12)).foregroundStyle(error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)).lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Not now") { asked = true }
            Button("Turn on") {
                error = LoginItem.set(true)
                if error == nil { asked = true }
            }
            .buttonStyle(.borderedProminent).tint(.brand)
        }
        .frame(height: JobCard.height - 24)
        .card()
    }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Turns opening at login on or off. Returns a message if it didn't work.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            Log.app.error("Launch at login failed: \(error.localizedDescription, privacy: .public)")
            return "Couldn’t change this: \(error.localizedDescription)"
        }
    }
}

/// Live camera, filling the same space as the printer.
struct CameraView: View {
    /// False while another page covers it.
    var active = true
    @EnvironmentObject var p: Printer
    @StateObject private var camera = CameraViewModel()
    @State private var onScreen = false

    var body: some View {
        ZStack {
            Color.black
            if let image = camera.image {
                Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                    .blur(radius: 30, opaque: true).opacity(0.55)
                Image(nsImage: image).resizable().scaledToFit()
                    .opacity(camera.status == .live ? 1 : 0.5)
            } else {
                VStack(spacing: 10) {
                    if case .trouble(let why) = camera.status {
                        Image(systemName: "video.slash").font(.system(size: 24))
                        Text(why).font(.system(size: 12.5)).multilineTextAlignment(.center)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Connecting to camera…").font(.system(size: 12.5))
                    }
                }
                .foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 40)
            }
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if camera.image != nil {
                let live = camera.status == .live
                HStack(spacing: 5) {
                    Circle().fill(live ? .red : .orange).frame(width: 6, height: 6)
                    Text(live ? "Live" : "Reconnecting…").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(.black.opacity(0.55)))
                .padding(12)
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("Printer camera")
        .background(WindowVisibility(visible: $onScreen))
        // Only streams while somebody can see it.
        .task(id: [p.mode, p.host, p.accessCode, p.serial, active && onScreen ? "on" : ""]) {
            if active && onScreen { await camera.watch { try await p.localTarget() } }
        }
    }
}

/// Reports whether the window is open and not completely covered.
struct WindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    final class Probe: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = window.map { w in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in self?.report() }
            }
            report()
        }
        private func report() {
            let v = window?.occlusionState.contains(.visible) == true
            DispatchQueue.main.async { [weak self] in self?.onChange?(v) }
        }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onChange = { [$visible] in $visible.wrappedValue = $0 }
        return v
    }
    func updateNSView(_ v: Probe, context: Context) {}
}
