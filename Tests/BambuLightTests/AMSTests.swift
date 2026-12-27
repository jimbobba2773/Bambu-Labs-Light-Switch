import XCTest
@testable import BambuLight

final class AMSTests: XCTestCase {
    static let report: [String: Any] = ["ams": ["tray_now": "1", "tray_exist_bits": "b", "ams": [["id": "0", "humidity": "5", "tray": [
        ["id": "0", "tray_type": "PLA", "tray_sub_brands": "PLA Basic", "tray_color": "FF6A13FF", "remain": 62, "tag_uid": "A1B2000000000100", "cols": ["FF6A13FF"]],
        ["id": "1", "tray_type": "PETG", "tray_sub_brands": "", "tray_color": "000000FF", "remain": 0, "tag_uid": "0000000000000000"],
        ["id": "2", "tray_type": "PLA", "tray_color": "FFFFFFFF", "remain": -1, "tag_uid": "0000000000000000"],
        ["id": "3", "tray_type": "PLA", "tray_sub_brands": "PLA Silk", "tray_color": "FF0000FF", "remain": 8, "tag_uid": "77", "cols": ["FF0000FF", "0000FFFF"]],
    ]]]]]

    func testSlots() {
        var a = AMSTracker()
        a.update(with: Self.report)
        let unit = a.shown[0], s = unit.slots
        XCTAssertEqual(s.map(unit.label), ["A1", "A2", "A3", "A4"])
        XCTAssertEqual(s.map(\.level), [62, nil, nil, 8])               // no tag, no reading
        XCTAssertEqual(s.map(\.loaded), [true, true, false, true])      // A3 kept its settings, but the spool is gone
        XCTAssertEqual(s.map { a.isActive($0, in: unit) }, [false, true, false, false])
        XCTAssertEqual(s[3].fills.count, 2)
    }

    func testPartialUpdatesAndEmptySlots() {
        var a = AMSTracker()
        a.update(with: Self.report)
        a.update(with: ["nozzle_temper": 200])
        a.update(with: ["ams": ["tray_now": "0", "ams": [["id": "0", "tray": [["id": "0", "remain": 61]]]]]])
        XCTAssertEqual(a.shown[0].slots[0].level, 61)
        XCTAssertEqual(a.shown[0].slots[0].type, "PLA")
        XCTAssertTrue(a.isActive(a.shown[0].slots[0], in: a.shown[0]))
        a.update(with: ["ams": ["ams": [["id": "0", "tray": [["id": "0"]]]]]])
        XCTAssertFalse(a.shown[0].slots[0].loaded)
        XCTAssertNil(a.shown[0].slots[0].level)
        a.update(with: ["ams": ["ams": [["id": "0", "humidity": "4"]]]])
        XCTAssertEqual(a.shown[0].slots.count, 4)
    }

    func testAMSHT() {
        var a = AMSTracker()
        a.update(with: ["ams": ["tray_now": "128", "ams": [["id": "128", "tray": [["id": "0", "tray_type": "PA-CF", "tray_color": "111111FF"]]]]]])
        XCTAssertEqual(a.shown[0].label(a.shown[0].slots[0]), "HT-A")
        XCTAssertTrue(a.isActive(a.shown[0].slots[0], in: a.shown[0]))
    }

    @MainActor func testWindowGrowsForTheAMS() {
        let p = Printer(live: false)
        defer { UserDefaults.standard.removeObject(forKey: "showAMS") }
        XCTAssertEqual(p.popoverSize, Layout.size)
        p.ams.update(with: Self.report)
        XCTAssertEqual(p.popoverSize.height, Layout.height + AMSCard.height(units: 1) + 10)
        p.showAMS = false
        XCTAssertEqual(p.popoverSize, Layout.size)
    }
}
