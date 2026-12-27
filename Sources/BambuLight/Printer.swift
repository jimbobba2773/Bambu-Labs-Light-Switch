import Foundation
import SwiftUI
import Security

@MainActor
final class Printer: ObservableObject {
    @Published var status = "Not configured"
    @Published var connected = false
    @Published var nozzle: Double?
    @Published var nozzleTarget: Double?
    @Published var bed: Double?
    @Published var bedTarget: Double?
    @Published var chamber: Double?
    @Published var lightOn = false
    @Published var gcodeState = ""
    @Published var progress: Int?
    @Published var remainingMinutes: Int?
    @Published var jobName = ""
    @Published var jobFile = ""
    @Published var layer: Int?
    @Published var layerCount: Int?
    @Published var filament = FilamentTracker()
    @Published var humidity = HumidityTracker()
    @Published var ams = AMSTracker()
    @Published var speed = SpeedState()
    @Published var control = JobControlState()

    enum CloudStep { case credentials, needsCode, needsTFA(String) }

    @AppStorage("mode") var mode = "lan"          // "lan" or "cloud"
    @AppStorage("host") var host = ""
    @AppStorage("serial") var serial = ""
    @AppStorage("cloudUid") var cloudUid = ""
    @AppStorage("cloudEmail") var cloudEmail = ""
    @AppStorage("cloudRegion") var cloudRegion = CloudRegion.global.rawValue
    @AppStorage("notifyPrints") var notifyPrints = true
    @AppStorage("lightHotkey") var lightHotkey = true
    @AppStorage("menuBarProgress") var menuBarProgress = false
    @AppStorage("loadModel") var loadModel = true
    @AppStorage("showNozzle") var showNozzle = true
    @AppStorage("showBed") var showBed = true
    @AppStorage("showChamber") var showChamber = true      // only on models with a sensor
    @AppStorage("showHumidity") var showHumidity = true    // only when an AMS reports it
    @AppStorage("showAMS") var showAMS = true              // the spools; only when there is an AMS
    @AppStorage("scheduleEnabled") var scheduleEnabled = false
    @AppStorage("scheduleOn") var scheduleOn = 18 * 60       // minutes since midnight
    @AppStorage("scheduleOff") var scheduleOff = 23 * 60
    @AppStorage("modelChoice") var modelChoice = "auto"   // "auto" = detect from the serial number
    @Published var accessCode: String = ""
    @Published var cloudToken: String = ""
    @Published var cloudStep: CloudStep = .credentials
    @Published var cloudBusy = false
    @Published var cloudError: String?
    @Published var devices: [CloudDevice] = []

    private let mqtt = MQTTClient()
    private var pendingLight: (state: Bool, until: Date)?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var reportedLightNodes: [String] = []
    private var speedTask: Task<Void, Never>?
    private var controlTask: Task<Void, Never>?
    private var search: (serial: String, task: Task<String?, Never>)?
    private var lastSerial: String?
    private var lastScheduled: Bool?
    private var pendingScheduled: Bool?
    private let hotKey = HotKey()

    /// `live: false` creates an inert printer (no Keychain, network, shortcut or notifications) for previews and tests.
    init(live: Bool = true) {
        guard live else { return }
        accessCode = Keychain.read("accessCode") ?? ""
        cloudToken = Keychain.read("cloudToken") ?? ""
        mqtt.onState = { [weak self] s in
            Task { @MainActor in self?.handleState(s) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isConfigured else { return }
                self.reconnectAttempt = 0
                self.connect()
            }
        }
        mqtt.onMessage = { [weak self] _, data in
            Task { @MainActor in self?.handle(data) }
        }
        hotKey.onPress = { [weak self] in Task { @MainActor in _ = self?.toggleLight() } }
        applyPreferences()
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                self?.scheduleTick()
            }
        }
        if isConfigured { connect() }
    }

    var model: PrinterModel { PrinterModel(rawValue: modelChoice) ?? PrinterModel.detect(serial: serial) ?? .p1s }

    /// The light to control: what the printer reports if it differs from the model's usual name.
    var lightNode: String { PrinterModel.chooseLightNode(model: model, reported: reportedLightNodes) }

    private var api: CloudAPI { CloudAPI(region: CloudRegion(rawValue: cloudRegion) ?? .global) }

    var phase: JobPhase { JobPhase(gcodeState: gcodeState) }

    enum Reading { case nozzle, bed, chamber, humidity }

    /// Readings to show on the main page: those turned on that this printer actually has.
    var readings: [Reading] {
        var r: [Reading] = []
        if showNozzle { r.append(.nozzle) }
        if showBed { r.append(.bed) }
        if showChamber && model.hasChamberSensor { r.append(.chamber) }
        if showHumidity && humidity.wettest != nil { r.append(.humidity) }
        return r
    }

    /// Height of the AMS card, or 0 when it isn't shown.
    var amsHeight: CGFloat { showAMS ? AMSCard.height(units: ams.shown.count) : 0 }

    /// The menu bar window grows to fit the AMS, so the printer keeps its size.
    var popoverSize: CGSize { CGSize(width: Layout.width, height: Layout.height + (amsHeight > 0 ? amsHeight + 10 : 0)) }

    /// How much of the part stands on the plate (0–1): layers when reported, otherwise the time-based percentage.
    var builtFraction: Double {
        if let l = layer, let n = layerCount, n > 0 { return min(max(Double(l) / Double(n), 0), 1) }
        return min(max(Double(progress ?? 0) / 100, 0), 1)
    }

    /// The file to read the current print's shape from. In cloud mode the address and access code are filled in by `localTarget`.
    var printFileJob: PrintFile.Job? {
        guard loadModel, connected, phase == .printing || phase == .paused || phase == .finished, !jobName.isEmpty || !jobFile.isEmpty else { return nil }
        let lan = mode == "lan"
        return .init(host: lan ? host.trimmingCharacters(in: .whitespaces) : "", serial: serial, accessCode: lan ? accessCode : "", name: jobName, file: jobFile)
    }

    /// The name given to the printer in Bambu Cloud when known, otherwise its model.
    var displayName: String { (mode == "cloud" ? devices.first { $0.id == serial }?.name : nil) ?? model.name }

    enum Health { case ok, busy, offline, error, idle }

    /// Coarse connection state for the UI, derived from the status text.
    var health: Health {
        if connected { return .ok }
        if status == "Not configured" { return .idle }
        if status.hasPrefix("Connecting") || status.hasPrefix("Waiting") { return status.hasPrefix("Waiting") ? .offline : .busy }
        if status == "Disconnected" || status.hasPrefix("Reconnecting") || status.hasPrefix("Connection failed") { return .offline }
        return .error
    }

    var hasCamera: Bool { model.supportsCamera }

    /// The camera and the print file always come straight from the printer over the local network. When signed in to Bambu Cloud,
    /// the account supplies the access code and the printer is looked up on the network.
    func localTarget() async throws -> LocalTarget {
        let id = serial
        if mode == "lan" { return LocalTarget(host: host.trimmingCharacters(in: .whitespaces), accessCode: accessCode, serial: id) }
        if devices.first(where: { $0.id == id })?.accessCode == nil {
            devices = try await api.devices(token: cloudToken)
        }
        guard let code = devices.first(where: { $0.id == id })?.accessCode else {
            throw CloudError.message("Bambu Cloud didn’t provide the printer’s access code. Connect over the local network in Settings instead.")
        }
        guard let ip = await locate(id) else {
            throw CloudError.message("Can’t find the printer on this network. Your Mac has to be on the same network as the printer.")
        }
        return LocalTarget(host: ip, accessCode: code, serial: id)
    }

    /// The camera and the print file often ask at the same moment, so they share one search.
    private func locate(_ id: String) async -> String? {
        if let s = search, s.serial == id { return await s.task.value }
        let task = Task { await PrinterDiscovery.locate(serial: id) }
        search = (id, task)
        let ip = await task.value
        if search?.task == task { search = nil }
        return ip
    }

    var isConfigured: Bool {
        mode == "cloud" ? (!cloudToken.isEmpty && !cloudUid.isEmpty && !serial.isEmpty)
                        : (!host.isEmpty && !serial.isEmpty && !accessCode.isEmpty)
    }

    func saveAndConnect() {
        let saved = Keychain.write("accessCode", accessCode)
        connect()
        if !saved { status = "Connecting, but the Keychain write failed" }
    }

    /// Forget the pinned printer certificate (e.g. after a firmware update or printer replacement) and reconnect.
    func forgetCertificate() {
        CertPins.forget(serial)
        connect()
    }

    /// Registers or removes the global shortcut and asks for notification permission, per the current settings.
    func applyPreferences() {
        if lightHotkey { hotKey.register() } else { hotKey.unregister() }
        if notifyPrints { Notifier.requestPermission() }
    }

    /// Applies the daily schedule when it flips between on and off. It acts on changes only, so enabling it or
    /// launching the app never overrides the light; a change missed while offline or asleep is applied once connected.
    func scheduleTick(now: Date = Date()) {
        guard scheduleEnabled,
              let desired = LightSchedule.shouldBeOn(minute: LightSchedule.minuteOfDay(now), on: scheduleOn, off: scheduleOff) else {
            lastScheduled = nil; pendingScheduled = nil
            return
        }
        if let last = lastScheduled, last != desired { pendingScheduled = desired }
        lastScheduled = desired
        if let want = pendingScheduled, connected {
            pendingScheduled = nil
            if lightOn != want { setLight(want) }
        }
    }

    /// For the keyboard shortcut and a right-click on the menu bar icon. False when there is no connection to do it over.
    func toggleLight() -> Bool {
        guard connected else { return false }
        setLight(!lightOn)
        return true
    }

    private func handleState(_ s: String) {
        status = s
        connected = (s == "Connected")
        if s == "Connected" {
            reconnectAttempt = 0
            requestFullStatus()
        } else if s == "Disconnected" || s.hasPrefix("Connection failed") {
            scheduleReconnect()
        } else if s == "Rejected — check credentials" {
            reconnectTask?.cancel()
            if mode == "cloud" {
                // Cloud tokens expire; force a fresh sign-in.
                signOut()
                cloudError = "Your Bambu Cloud session expired. Please sign in again."
            }
        }
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        guard isConfigured else { return }
        let delay = min(60.0, 2.0 * pow(2.0, Double(reconnectAttempt)))
        reconnectAttempt += 1
        status = "Reconnecting in \(Int(delay))s…"
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.connect()
        }
    }

    /// Called when the LAN/Cloud picker changes: drop the old session and join the new one if it's ready.
    func modeChanged() {
        reconnectTask?.cancel()
        reconnectAttempt = 0
        mqtt.disconnect()
        connected = false
        if isConfigured { connect() } else { status = "Not configured" }
    }

    func connect() {
        reconnectTask?.cancel()
        guard isConfigured else { status = "Not configured"; return }
        if let last = lastSerial, last != serial {      // don't show one printer's spools for another
            ams = AMSTracker(); humidity = HumidityTracker(); filament = FilamentTracker(); speed = SpeedState()
        }
        lastSerial = serial
        let topics = ["device/\(serial)/report"]
        if mode == "cloud" {
            mqtt.connect(host: api.mqttHost, verifyCert: true, username: "u_\(cloudUid)",
                         password: cloudToken, subscribe: topics)
        } else {
            let key = serial
            mqtt.connect(host: host.trimmingCharacters(in: .whitespaces), pin: { CertPins.check(key, $0) }, username: "bblp",
                         password: accessCode, subscribe: topics)
        }
    }

    // MARK: Cloud sign-in

    private func cloud(_ work: @escaping () async throws -> Void) {
        cloudBusy = true; cloudError = nil
        Task {
            do { try await work() } catch { cloudError = error.localizedDescription }
            cloudBusy = false
        }
    }

    private func finishSignIn(token: String) async throws {
        let uid = try await api.userId(token: token)
        guard Keychain.write("cloudToken", token) else {
            throw CloudError.message("Couldn't save your sign-in to the Keychain. Check that BambuLight is allowed to use it.")
        }
        cloudToken = token; cloudUid = uid; cloudStep = .credentials
        try await loadDevices()
    }

    func signIn(password: String) {
        let email = cloudEmail.trimmingCharacters(in: .whitespaces)
        cloud {
            switch try await self.api.login(email: email, password: password) {
            case .token(let t): try await self.finishSignIn(token: t)
            case .needsCode:
                try await self.api.sendCode(email: email)
                self.cloudStep = .needsCode
            case .needsTFA(let key): self.cloudStep = .needsTFA(key)
            }
        }
    }

    func submitCode(_ code: String) {
        let email = cloudEmail.trimmingCharacters(in: .whitespaces)
        let step = cloudStep
        cloud {
            switch step {
            case .needsTFA(let key): try await self.finishSignIn(token: self.api.tfa(key: key, code: code))
            default: try await self.finishSignIn(token: self.api.login(email: email, code: code))
            }
        }
    }

    func refreshDevices() { cloud { try await self.loadDevices() } }

    private func loadDevices() async throws {
        devices = try await api.devices(token: cloudToken)
        if serial.isEmpty || !devices.contains(where: { $0.id == serial }) { serial = devices.first?.id ?? "" }
    }

    func signOut() {
        reconnectTask?.cancel()
        mqtt.disconnect()
        Keychain.write("cloudToken", "")
        cloudToken = ""; cloudUid = ""; devices = []; cloudStep = .credentials
        connected = false; status = "Not configured"
    }

    func requestFullStatus() {
        send(["pushing": ["sequence_id": "1", "command": "pushall"]])
    }

    func setLight(_ on: Bool) {
        lightOn = on
        pendingLight = (on, Date().addingTimeInterval(3)) // ignore stale reports briefly
        // If the printer never confirms, resync (or roll back when offline) instead of showing a wrong state.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, let pend = self.pendingLight, pend.state == on else { return }
            self.pendingLight = nil
            if self.connected { self.requestFullStatus() } else { self.lightOn = !on }
        }
        send(["system": ["sequence_id": "0", "command": "ledctrl", "led_node": lightNode,
                         "led_mode": on ? "on" : "off", "led_on_time": 500, "led_off_time": 500,
                         "loop_times": 0, "interval_time": 0]])
    }

    /// Speed can be changed while a job is printing or paused.
    var canChangeSpeed: Bool { connected && speed.shown != nil && (phase == .printing || phase == .paused) }

    func setSpeed(_ s: PrintSpeed) {
        guard canChangeSpeed, s != speed.shown else { return }
        speed.request(s)
        send(["print": ["sequence_id": "0", "command": "print_speed", "param": "\(s.rawValue)"]])
        speedTask?.cancel()
        speedTask = Task { [weak self] in
            func wait(_ seconds: UInt64) async -> Bool {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                return !Task.isCancelled
            }
            guard await wait(4) else { return }
            if self?.speed.pending != nil {      // no word yet: ask for the current state before giving up
                self?.requestFullStatus()
                guard await wait(4) else { return }
                self?.speed.giveUp()
            }
            guard await wait(8) else { return }
            self?.speed.clearRefusal()
        }
    }

    func canSend(_ c: JobCommand) -> Bool {
        guard connected, control.pending == nil else { return false }
        switch c {
        case .pause: return phase == .printing
        case .resume: return phase == .paused
        case .stop: return phase.isActive
        }
    }

    func control(_ c: JobCommand) {
        guard canSend(c) else { return }
        control.request(c)
        send(["print": ["sequence_id": "0", "command": c.rawValue, "param": ""]])
        controlTask?.cancel()
        controlTask = Task { [weak self] in
            func wait(_ seconds: UInt64) async -> Bool {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                return !Task.isCancelled
            }
            // The printer finishes its current moves first, so this takes longer than a speed change.
            guard await wait(15) else { return }
            if self?.control.pending != nil {
                self?.requestFullStatus()
                guard await wait(10) else { return }
                self?.control.giveUp()
            }
            guard await wait(8) else { return }
            self?.control.clearRefusal()
        }
    }

    private func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        mqtt.publish(topic: "device/\(serial)/request", payload: data)
    }

    private func notifyIfPrintEnded(from old: String, to new: String) {
        guard notifyPrints, ["RUNNING", "PREPARE", "PAUSE"].contains(old), old != new else { return }
        switch new {
        case "FINISH": Notifier.post(title: "Print finished", body: "\(model.name) has finished printing.")
        case "FAILED": Notifier.post(title: "Print failed", body: "\(model.name) stopped with an error.")
        default: break
        }
    }

    private func handle(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = root["print"] as? [String: Any] else { return }
        func num(_ k: String) -> Double? { (p[k] as? NSNumber)?.doubleValue }
        if let v = num("nozzle_temper") { nozzle = v }
        if let v = num("nozzle_target_temper") { nozzleTarget = v }
        if let v = num("bed_temper") { bed = v }
        if let v = num("bed_target_temper") { bedTarget = v }
        if let v = num("chamber_temper") { chamber = v }
        if let v = p["gcode_state"] as? String {
            if control.pending != .stop { notifyIfPrintEnded(from: gcodeState, to: v) }     // no "failed" alert for a print the user stopped here
            gcodeState = v
        }
        if let v = num("mc_percent") { progress = Int(v) }
        if let v = num("mc_remaining_time") { remainingMinutes = Int(v) }
        if let v = p["subtask_name"] as? String { jobName = v }
        if let v = p["gcode_file"] as? String { jobFile = v }
        if let v = num("layer_num") { layer = Int(v) }
        if let v = num("total_layer_num") { layerCount = Int(v) }
        var f = filament
        f.update(with: p)
        if f != filament { filament = f }
        var h = humidity
        h.update(with: p)
        if h != humidity { humidity = h }
        var a = ams
        a.update(with: p)
        if a != ams { ams = a }
        var s = speed
        s.update(with: p)
        if s != speed { speed = s }
        var c = control
        c.update(with: p, phase: phase)
        if c != control { control = c }
        if let lights = p["lights_report"] as? [[String: Any]] {
            let nodes = lights.compactMap { $0["node"] as? String }
            if !nodes.isEmpty { reportedLightNodes = nodes }
        }
        if let lights = p["lights_report"] as? [[String: Any]],
           let l = lights.first(where: { $0["node"] as? String == lightNode }),
           let mode = l["mode"] as? String {
            let reported = (mode == "on")
            if let pend = pendingLight {
                if reported == pend.state { pendingLight = nil }   // confirmed
                else if pend.until > Date() { return }
                else { pendingLight = nil }
            }
            lightOn = reported
        }
    }
}

enum Keychain {
    static func read(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "BambuLight", kSecAttrAccount as String: key,
                                kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult
    static func write(_ key: String, _ value: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: "BambuLight", kSecAttrAccount as String: key]
        let deleted = SecItemDelete(base as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else { return false }
        if value.isEmpty { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// Trust-on-first-use pinning of the printer's self-signed certificate (SHA-256 of the leaf), keyed by serial.
enum CertPins {
    private static func key(_ serial: String) -> String { "certPin.\(serial)" }
    /// Called from the network queue. First sight of a printer pins it; later connections must match.
    static func check(_ serial: String, _ fingerprint: String) -> Bool {
        if let pinned = UserDefaults.standard.string(forKey: key(serial)) { return pinned == fingerprint }
        UserDefaults.standard.set(fingerprint, forKey: key(serial))
        return true
    }
    static func isPinned(_ serial: String) -> Bool { UserDefaults.standard.string(forKey: key(serial)) != nil }
    static func forget(_ serial: String) { UserDefaults.standard.removeObject(forKey: key(serial)) }
}
