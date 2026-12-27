import SwiftUI

/// What is loaded in each AMS slot. Printers send partial updates, so everything is remembered here.
struct AMSTracker: Equatable {
    struct Slot: Equatable, Identifiable {
        let id: Int
        /// Loaded or not, going by the last report.
        var loaded = false
        var type = ""               // "PLA"; empty when the printer doesn't know what the spool is
        var name = ""               // "PLA Basic"; Bambu spools only
        var colors: [String] = []   // "RRGGBBAA"
        var tagged = false          // has a readable Bambu RFID tag
        var remain = -1

        /// Percent left. Only spools with a Bambu tag have a real reading; others report -1 or a meaningless 0.
        var level: Int? { loaded && tagged && (0...100).contains(remain) ? remain : nil }
        var fills: [Color] { colors.compactMap(FilamentTracker.parse).map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    }

    struct Unit: Equatable, Identifiable {
        let id: Int
        var slots: [Slot] = []

        /// The way Bambu names slots: A1 to D4, and HT-A for the single-spool AMS HT.
        func label(_ slot: Slot) -> String {
            func letter(_ i: Int) -> String { String(UnicodeScalar(UInt8(65 + min(max(i, 0), 25)))) }
            return id < 128 ? letter(id) + "\(slot.id + 1)" : "HT-" + letter(id - 128)
        }
    }

    private(set) var units: [Unit] = []
    private var active: Int?

    mutating func update(with print: [String: Any]) {
        guard let ams = print["ams"] as? [String: Any] else { return }
        if let now = Self.int(ams["tray_now"]) { active = now }
        for u in ams["ams"] as? [[String: Any]] ?? [] {
            guard let id = Self.int(u["id"]), id >= 0, let trays = u["tray"] as? [[String: Any]] else { continue }
            var unit = units.first { $0.id == id } ?? Unit(id: id)
            for t in trays {
                guard let s = Self.int(t["id"]), (0..<4).contains(s) else { continue }
                var slot = unit.slots.first { $0.id == s } ?? Slot(id: s)
                if Set(t.keys).isSubset(of: ["id", "state"]) {
                    slot = Slot(id: s)      // this is how an empty slot is reported
                } else {
                    slot.loaded = true
                    if let v = t["tray_type"] as? String { slot.type = v }
                    if let v = t["tray_sub_brands"] as? String { slot.name = v }
                    if let v = t["tray_color"] as? String {
                        let several = t["cols"] as? [String] ?? []
                        slot.colors = several.count > 1 && several.contains(v) ? several : [v]
                    }
                    if let v = t["tag_uid"] as? String { slot.tagged = v.contains { $0 != "0" } }
                    if let v = Self.int(t["remain"]) { slot.remain = v }
                }
                unit.slots.removeAll { $0.id == s }
                unit.slots.append(slot)
            }
            unit.slots.sort { $0.id < $1.id }
            units.removeAll { $0.id == id }
            units.append(unit)
        }
        units.sort { $0.id < $1.id }
        // A slot can keep its settings after the spool is taken out; this says what is really there. Not used by the AMS HT.
        if let bits = (ams["tray_exist_bits"] as? String).flatMap({ Int($0, radix: 16) }) {
            for i in units.indices where units[i].id < 4 {
                for j in units[i].slots.indices {
                    units[i].slots[j].loaded = bits >> (units[i].id * 4 + units[i].slots[j].id) & 1 == 1
                }
            }
        }
    }

    /// Units with anything to show.
    var shown: [Unit] { units.filter { !$0.slots.isEmpty } }

    func isActive(_ slot: Slot, in unit: Unit) -> Bool {
        slot.loaded && active == (unit.id < 128 ? unit.id * 4 + slot.id : unit.id)
    }

    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }
}

/// The spools in the AMS: colour, how much is left, type, and which one is in use. One row per unit.
struct AMSCard: View {
    @EnvironmentObject var p: Printer
    private static let row: CGFloat = 34
    private static let gap: CGFloat = 8

    static func height(units: Int) -> CGFloat { units == 0 ? 0 : 20 + CGFloat(units) * row + CGFloat(units - 1) * gap }

    var body: some View {
        VStack(spacing: Self.gap) {
            ForEach(p.ams.shown) { unit in
                HStack(spacing: 4) {
                    ForEach(unit.slots) { SlotView(slot: $0, label: unit.label($0), active: p.ams.isActive($0, in: unit)) }
                }
                .frame(height: Self.row)
            }
        }
        .padding(.horizontal, -4)
        .card(padding: 10)
        .opacity(p.connected ? 1 : 0.45)
    }

    private struct SlotView: View {
        let slot: AMSTracker.Slot
        let label: String
        let active: Bool

        var body: some View {
            HStack(spacing: 6) {
                spool
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(slot.loaded ? .primary : .secondary)
                    Text(slot.level.map { "\(label) \($0)%" } ?? label)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded)).foregroundStyle(.secondary).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6).padding(.trailing, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.brand.opacity(active ? 0.14 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.brand.opacity(active ? 0.9 : 0), lineWidth: 1.5))
            .help(description)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
        }

        private var title: String { !slot.loaded ? "Empty" : slot.type.isEmpty ? "Not set" : slot.type }

        /// Fills up from the bottom with the filament's colour. Full when the amount isn't known.
        private var spool: some View {
            let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            let fill = LinearGradient(colors: slot.fills.count > 1 ? slot.fills : Array(repeating: slot.fills.first ?? .gray.opacity(0.35), count: 2),
                                      startPoint: .leading, endPoint: .trailing)
            return ZStack(alignment: .bottom) {
                if slot.loaded {
                    Rectangle().fill(fill).opacity(0.22)
                    Rectangle().fill(fill).frame(height: 24 * CGFloat(max(slot.level ?? 100, 4)) / 100)
                }
            }
            .frame(width: 16, height: 24)
            .clipShape(shape)
            // The outline keeps white and black filament visible on any background.
            .overlay(shape.strokeBorder(.primary.opacity(slot.loaded ? 0.28 : 0.35), style: StrokeStyle(lineWidth: 1, dash: slot.loaded ? [] : [2.5, 2.5])))
        }

        private var description: String {
            guard slot.loaded else { return "\(label): empty" }
            let what = !slot.name.isEmpty ? slot.name : slot.type.isEmpty ? "unknown filament" : slot.type
            return "\(label): \(what)" + (slot.level.map { ", \($0)% left" } ?? ", amount left not known") + (active ? ", in use" : "")
        }
    }
}
