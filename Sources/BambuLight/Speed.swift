import Foundation

/// The printer's own speed modes, numbered as it reports them.
enum PrintSpeed: Int, CaseIterable, Identifiable {
    case silent = 1, standard, sport, ludicrous

    var id: Int { rawValue }
    var name: String { ["Silent", "Standard", "Sport", "Ludicrous"][rawValue - 1] }
    /// Speed relative to Standard.
    var percent: Int { [50, 100, 124, 166][rawValue - 1] }
}

/// The current speed plus a change waiting for the printer to confirm it. The new speed shows straight away, and goes
/// back if the printer refuses or never answers.
struct SpeedState: Equatable {
    private(set) var reported: PrintSpeed?
    private(set) var pending: PrintSpeed?
    private(set) var refused = false

    /// Nil until the printer has reported a speed.
    var shown: PrintSpeed? { pending ?? reported }

    mutating func request(_ s: PrintSpeed) { pending = s; refused = false }

    mutating func update(with print: [String: Any]) {
        // The printer's answer to the command itself
        if pending != nil, print["command"] as? String == "print_speed",
           let result = (print["result"] as? String)?.lowercased(), result.contains("fail") {
            giveUp()
        }
        if let v = (print["spd_lvl"] as? NSNumber)?.intValue, let s = PrintSpeed(rawValue: v) {
            reported = s
            if s == pending { pending = nil }
        }
    }

    mutating func giveUp() {
        guard pending != nil else { return }
        pending = nil; refused = true
    }

    mutating func clearRefusal() { refused = false }
}
