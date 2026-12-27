import SwiftUI

struct SettingsView: View {
    enum Tab: String, CaseIterable { case printer = "Printer", light = "Light", general = "General" }

    @EnvironmentObject var p: Printer
    let open: (ContentView.Page) -> Void
    @EnvironmentObject var desktop: DesktopWindow
    @Environment(\.isDesktopWindow) private var isDesktopWindow
    @AppStorage(DesktopWindow.onTopKey) private var onTop = true
    @State var tab: Tab = .printer
    @State private var launchAtLogin = LoginItem.isOn
    @State private var launchError: String?
    @AppStorage("flatView") private var flatView = false
    @AppStorage("cameraView") private var cameraView = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.borderedProminent).tint(.brand)
            }
            .padding(.leading, isDesktopWindow ? 40 : 18).padding(.trailing, 18).padding(.top, 14).padding(.bottom, 12)
            Picker("Section", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 18)
            Form {
                switch tab {
                case .printer:
                    ConnectionSections(done: close)
                    modelSection
                case .light: lightSections
                case .general: generalSections
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .onChange(of: p.notifyPrints) { _ in p.applyPreferences() }
        .onChange(of: onTop) { _ in desktop.applyLevel() }
        .onChange(of: p.lightHotkey) { _ in p.applyPreferences() }
    }

    private func close() { open(p.isConfigured ? .home : .setup) }

    private var modelSection: some View {
        Section {
            Picker("Model", selection: p.$modelChoice) {
                Text("Automatic (\(PrinterModel.detect(serial: p.serial)?.name ?? "P1S"))").tag("auto")
                ForEach(PrinterModel.allCases) { Text($0.name).tag($0.rawValue) }
            }
        }
    }

    @ViewBuilder private var lightSections: some View {
        Section {
            Toggle("Keyboard shortcut", isOn: p.$lightHotkey)
        } footer: { note("Press ⌃⌥L in any app, or right-click the menu bar icon, to switch the light.") }
        Section {
            Toggle("Daily schedule", isOn: p.$scheduleEnabled.animation())
            if p.scheduleEnabled {
                DatePicker("Turn on", selection: minutes(p.$scheduleOn), displayedComponents: .hourAndMinute)
                DatePicker("Turn off", selection: minutes(p.$scheduleOff), displayedComponents: .hourAndMinute)
            }
        } footer: { note("Runs while the app is open and connected to the printer.") }
    }

    @ViewBuilder private var generalSections: some View {
        Section {
            Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                launchError = LoginItem.set(on)
                launchAtLogin = LoginItem.isOn
            }))
            if let launchError { Text(launchError).font(.caption).foregroundStyle(.red) }
            Toggle("Notify when a print ends", isOn: p.$notifyPrints)
        }
        Section {
            Toggle("Show desktop window", isOn: Binding(get: { desktop.isOpen }, set: { $0 ? desktop.open() : desktop.close() }))
            Toggle("Keep it above other windows", isOn: $onTop)
        } footer: { note("You can also drag the menu bar window by its top edge to pull it off.") }
        Section {
            Picker("Main picture", selection: mainPicture) {
                Text("3D model").tag(MainPicture.model)
                Text("Simple drawing").tag(MainPicture.simple)
                if p.hasCamera { Text("Live camera").tag(MainPicture.camera) }
            }
        } footer: { note(cameraNote) }
        Section {
            Toggle("Nozzle temperature", isOn: p.$showNozzle)
            Toggle("Bed temperature", isOn: p.$showBed)
            Toggle("Chamber temperature", isOn: p.model.hasChamberSensor ? p.$showChamber : .constant(false))
                .disabled(!p.model.hasChamberSensor)
            Toggle("AMS humidity", isOn: p.$showHumidity)
            Toggle("AMS filaments", isOn: p.$showAMS)
        } header: { Text("Show on main page") } footer: { note(readingsNote) }
        Section {
            Toggle("Show print progress in menu bar", isOn: p.$menuBarProgress)
            Toggle("Show the model being printed", isOn: p.$loadModel)
        } footer: { note("The model is read from the printer’s storage over your local network.") }
        Section {
            LabeledContent("Version", value: WhatsNew.currentVersion ?? "Development")
            Button("What’s New") { open(.whatsNew) }
            Link("Bambu Light on GitHub", destination: URL(string: "https://github.com/jimbobba2773/Bambu-Labs-Light-Switch")!)
            Button("Quit Bambu Light") { NSApplication.shared.terminate(nil) }
        } footer: { note("Not affiliated with Bambu Lab.") }
    }

    private enum MainPicture { case model, simple, camera }

    private var mainPicture: Binding<MainPicture> {
        Binding(get: { cameraView && p.hasCamera ? .camera : flatView ? .simple : .model }, set: {
            cameraView = $0 == .camera
            if $0 != .camera { flatView = $0 == .simple }      // the camera button goes back to the drawing used before
        })
    }

    private var cameraNote: String {
        p.hasCamera ? "The camera works on the same network as the printer, with LAN mode liveview turned on in the printer’s settings."
                    : "The live camera isn’t available for the \(p.model.name)."
    }

    private var readingsNote: String {
        (p.model.hasChamberSensor ? "" : "The \(p.model.name) has no chamber sensor. ")
            + (p.humidity.units.isEmpty ? "Humidity shows once an AMS reports it, from A (driest) to E (wettest)." : "Humidity runs from A (driest) to E (wettest).")
    }

    private func minutes(_ m: Binding<Int>) -> Binding<Date> {
        Binding(get: { LightSchedule.date(forMinute: m.wrappedValue) }, set: { m.wrappedValue = LightSchedule.minuteOfDay($0) })
    }
}

/// Footer text for a form section.
func note(_ s: String) -> some View {
    Text(s).font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
}

/// First run: the printer, a short welcome, and the connection form.
struct SetupView: View {
    @EnvironmentObject var p: Printer
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                StageBackdrop(lit: true, flat: true)
                SceneContainer(model: .p1s, state: .init(lightOn: true, progress: 1), shape: nil, active: false, turn: 0, dragging: false)
                    .accessibilityHidden(true)
            }
            .frame(height: 152)
            .clipped()
            VStack(spacing: 3) {
                Text("Connect your printer").font(.system(size: 20, weight: .bold))
                Text("Control its light from your menu bar.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Form { ConnectionSections(done: done) }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
        }
        .overlay(alignment: .topTrailing) {
            Button { NSApplication.shared.terminate(nil) } label: { ToolbarIcon(name: "power") }
                .buttonStyle(.plain).glass(in: Circle()).padding(12)
                .keyboardShortcut("q")
                .help("Quit Bambu Light").accessibilityLabel("Quit Bambu Light")
        }
    }
}

/// How to reach the printer, shared by first-run setup and settings.
struct ConnectionSections: View {
    @EnvironmentObject var p: Printer
    let done: () -> Void
    @StateObject private var discovery = PrinterDiscovery()
    @State private var password = ""
    @State private var code = ""

    var body: some View {
        Section {
            Picker("Connection", selection: p.$mode) {
                Text("Local network").tag("lan")
                Text("Bambu Cloud").tag("cloud")
            }
        }
        .onChange(of: p.mode) { _ in p.modeChanged() }
        .task { if p.mode == "cloud", !p.cloudToken.isEmpty, p.devices.isEmpty { p.refreshDevices() } }
        if p.mode == "cloud" { cloud } else { lan }
    }

    // MARK: Local network

    @ViewBuilder private var lan: some View {
        Section {
            ForEach(discovery.found) { d in
                Button { p.host = d.ip; p.serial = d.id } label: { row(d) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(p.serial == d.id ? .isSelected : [])
            }
            if discovery.found.isEmpty {
                Text(discovery.scanning ? "Looking for printers…" : "No printers found").foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("Nearby")
                Spacer()
                if discovery.scanning { ProgressView().controlSize(.mini) }
                else { Button("Search again") { discovery.start() }.buttonStyle(.link).font(.caption) }
            }
        }
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }

        Section {
            TextField("IP address", text: p.$host, prompt: Text("192.168.1.50"))
            TextField("Serial number", text: p.$serial, prompt: Text("Required"))
            SecureField("Access code", text: $p.accessCode, prompt: Text("Required"))
        } footer: { VStack(spacing: 14) {
            note("Turn on LAN Mode on the printer. All three are under Settings → WLAN / LAN.")
            PrimaryButton(title: "Connect") { p.saveAndConnect(); done() }
                .disabled(p.host.isEmpty || p.serial.isEmpty || p.accessCode.isEmpty)
        } }

        Section {
            if CertPins.isPinned(p.serial) {
                Button("Forget certificate") { p.forgetCertificate() }
                    .help("Use this if the printer was replaced or reset and shows “Certificate changed”")
            }
        }
    }

    private func row(_ d: DiscoveredPrinter) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "printer.fill").foregroundStyle(Color.brand).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(d.name)
                Text([PrinterModel.detect(serial: d.id)?.name, d.ip].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if p.serial == d.id { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.brand) }
        }
        .contentShape(Rectangle())
    }

    // MARK: Cloud

    @ViewBuilder private var cloud: some View {
        if p.cloudToken.isEmpty { signIn } else { account }
    }

    @ViewBuilder private var signIn: some View {
        switch p.cloudStep {
        case .credentials:
            Section {
                Picker("Region", selection: p.$cloudRegion) {
                    ForEach(CloudRegion.allCases) { Text($0.label).tag($0.rawValue) }
                }
                TextField("Email", text: p.$cloudEmail, prompt: Text("Required"))
                SecureField("Password", text: $password, prompt: Text("Required"))
            } footer: { VStack(spacing: 12) {
                note("Your password goes only to Bambu Lab and isn’t saved.")
                cloudStatus
                PrimaryButton(title: p.cloudBusy ? "Signing in…" : "Sign in") { p.signIn(password: password); password = "" }
                    .disabled(p.cloudEmail.isEmpty || password.isEmpty || p.cloudBusy)
            } }
        case .needsCode, .needsTFA:
            Section {
                TextField("Code", text: $code, prompt: Text("Required"))
            } footer: { VStack(spacing: 12) {
                note(isTFA ? "Enter the code from your authenticator app." : "Enter the code Bambu Lab emailed you.")
                cloudStatus
                PrimaryButton(title: p.cloudBusy ? "Checking…" : "Verify") { p.submitCode(code); code = "" }
                    .disabled(code.isEmpty || p.cloudBusy)
            } }
            Section {
                Button("Back") { p.cloudStep = .credentials }
            }
        }
    }

    @ViewBuilder private var account: some View {
        Section {
            if p.devices.isEmpty {
                Text(p.cloudBusy ? "Loading printers…" : "No printers on this account").foregroundStyle(.secondary)
            } else {
                Picker("Printer", selection: p.$serial) { ForEach(p.devices) { Text($0.name).tag($0.id) } }
            }
            LabeledContent("Account", value: p.cloudEmail)
        } footer: { VStack(spacing: 12) {
            cloudStatus
            PrimaryButton(title: "Connect") { p.connect(); done() }
                .disabled(p.serial.isEmpty)
        } }
        Section {
            Button("Sign out") { p.signOut() }
        }
    }

    @ViewBuilder private var cloudStatus: some View {
        if let e = p.cloudError { Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red) }
    }

    private var isTFA: Bool { if case .needsTFA = p.cloudStep { return true }; return false }
}
