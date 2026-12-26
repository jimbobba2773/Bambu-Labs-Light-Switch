import Foundation

enum JobCommand: String {
    case pause, resume, stop

    /// Whether the printer's state shows that the command took effect.
    func isDone(in phase: JobPhase) -> Bool {
        switch self {
        case .pause: phase == .paused || !phase.isActive
        case .resume: phase == .printing || phase == .preparing || !phase.isActive
        case .stop: !phase.isActive
        }
    }

    var progress: String { self == .pause ? "Pausing…" : self == .resume ? "Continuing…" : "Stopping…" }
    var refusal: String {
        "Print not \(self == .pause ? "paused" : self == .resume ? "continued" : "stopped"). The printer may need Developer Mode."
    }
}

/// A pause, continue or stop waiting for the printer to act on it.
struct JobControlState: Equatable {
    private(set) var pending: JobCommand?
    private(set) var refused: JobCommand?

    mutating func request(_ c: JobCommand) { pending = c; refused = nil }

    /// `phase` is the state after applying the same report.
    mutating func update(with print: [String: Any], phase: JobPhase) {
        guard let c = pending else { return }
        if print["command"] as? String == c.rawValue, (print["result"] as? String)?.lowercased().contains("fail") == true { giveUp() }
        else if c.isDone(in: phase) { pending = nil }
    }

    mutating func giveUp() {
        guard let c = pending else { return }
        pending = nil; refused = c
    }

    mutating func clearRefusal() { refused = nil }
}
