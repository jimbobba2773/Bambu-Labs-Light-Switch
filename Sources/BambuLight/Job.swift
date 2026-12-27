import Foundation

/// What the printer is doing, from its `gcode_state`.
enum JobPhase: Equatable {
    case idle, preparing, printing, paused, finished, failed

    init(gcodeState: String) {
        switch gcodeState.uppercased() {
        case "PREPARE", "SLICING": self = .preparing
        case "RUNNING": self = .printing
        case "PAUSE": self = .paused
        case "FINISH": self = .finished
        case "FAILED": self = .failed
        default: self = .idle
        }
    }

    var label: String {
        switch self {
        case .idle: "Ready"
        case .preparing: "Preparing"
        case .printing: "Printing"
        case .paused: "Paused"
        case .finished: "Finished"
        case .failed: "Stopped"
        }
    }

    /// A job is under way, so progress and time left mean something.
    var isActive: Bool { self == .preparing || self == .printing || self == .paused }
}

/// Follows the colour of the filament in use. Printers send partial updates, so tray colours and the active tray
/// can arrive in different messages and are remembered here.
struct FilamentTracker: Equatable {
    private var trays: [Int: String] = [:]
    private var external: String?
    private var active: Int?

    /// Tray number the printer uses for the external spool.
    private static let externalTray = 254

    mutating func update(with print: [String: Any]) {
        if let spool = print["vt_tray"] as? [String: Any], let c = spool["tray_color"] as? String { external = c }
        guard let ams = print["ams"] as? [String: Any] else { return }
        if let now = Self.int(ams["tray_now"]) { active = now }
        for unit in ams["ams"] as? [[String: Any]] ?? [] {
            guard let u = Self.int(unit["id"]) else { continue }
            for tray in unit["tray"] as? [[String: Any]] ?? [] {
                if let t = Self.int(tray["id"]), let c = tray["tray_color"] as? String { trays[u < 128 ? u * 4 + t : u] = c }
            }
        }
    }

    /// Red, green and blue (0–1) of the filament in use, when known.
    var rgb: (r: Double, g: Double, b: Double)? {
        guard let active else { return external.flatMap(Self.parse) }
        return (active == Self.externalTray ? external : trays[active]).flatMap(Self.parse)
    }

    /// Parses "RRGGBBAA". A fully transparent colour means the slot has none set.
    static func parse(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        guard hex.count == 8, let v = UInt32(hex, radix: 16), v & 0xFF != 0 else { return nil }
        return (Double(v >> 24 & 0xFF) / 255, Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255)
    }

    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }
}

/// "1h 35m", "12m".
func durationText(minutes: Int) -> String {
    minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
}
