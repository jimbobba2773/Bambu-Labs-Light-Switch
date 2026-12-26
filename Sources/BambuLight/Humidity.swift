import Foundation

/// AMS humidity as Bambu shows it: A is the driest, E the wettest.
enum HumidityLevel: Int, Comparable {
    case a = 1, b, c, d, e

    /// Printers report 1–5 with larger meaning drier; anything else means no reading.
    init?(reported: Int) {
        guard (1...5).contains(reported) else { return nil }
        self.init(rawValue: 6 - reported)
    }

    var letter: String { ["A", "B", "C", "D", "E"][rawValue - 1] }

    var meaning: String {
        switch self {
        case .a: "Very dry"
        case .b: "Dry"
        case .c: "Getting humid. Check the desiccant"
        case .d: "Humid. Replace the desiccant"
        case .e: "Very humid. Replace the desiccant"
        }
    }

    static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }
}

/// Remembers each AMS unit's humidity, because printers send partial updates.
struct HumidityTracker: Equatable {
    struct Unit: Equatable {
        let id: Int
        var level: HumidityLevel
        var percent: Int?       // only newer AMS units and firmware report this

        /// Standard units are numbered from 0; the single-spool AMS HT starts at 128.
        var name: String { id < 128 ? "AMS \(id + 1)" : "AMS HT \(id - 127)" }
    }
    private(set) var units: [Unit] = []

    mutating func update(with print: [String: Any]) {
        guard let ams = print["ams"] as? [String: Any] else { return }
        for u in ams["ams"] as? [[String: Any]] ?? [] {
            guard let id = Self.int(u["id"]) else { continue }
            let percent = Self.int(u["humidity_raw"]).flatMap { (1...100).contains($0) ? $0 : nil }
            let i = units.firstIndex { $0.id == id }
            if let level = Self.int(u["humidity"]).flatMap(HumidityLevel.init(reported:)) {
                if let i { units[i].level = level } else { units.append(Unit(id: id, level: level)); units.sort { $0.id < $1.id } }
            }
            if let percent, let i = units.firstIndex(where: { $0.id == id }) { units[i].percent = percent }
        }
    }

    /// The unit that most needs attention.
    var wettest: Unit? { units.max { ($0.level, $0.percent ?? 0) < ($1.level, $1.percent ?? 0) } }

    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }
}
