import XCTest
@testable import BambuLight

final class HumidityTests: XCTestCase {
    func testLevelsRunFromDryToWet() {
        XCTAssertEqual((1...5).compactMap { HumidityLevel(reported: $0)?.letter }, ["E", "D", "C", "B", "A"])
        XCTAssertNil(HumidityLevel(reported: 0))
        XCTAssertNil(HumidityLevel(reported: 6))
    }

    func testPartialUpdatesAndWettestUnit() {
        var h = HumidityTracker()
        h.update(with: ["ams": ["ams": [["id": "0", "humidity": "5"], ["id": "1", "humidity": "3", "humidity_raw": "41"]]]])
        XCTAssertEqual(h.units.map(\.level), [.a, .c])
        XCTAssertEqual(h.wettest?.name, "AMS 2")
        XCTAssertEqual(h.wettest?.percent, 41)
        h.update(with: ["ams": ["ams": [["id": "1"]]]])
        h.update(with: ["nozzle_temper": 200])
        XCTAssertEqual(h.wettest?.level, .c)
        h.update(with: ["ams": ["ams": [["id": "0", "humidity": "1"]]]])
        XCTAssertEqual(h.wettest?.name, "AMS 1")
    }

    func testNoReadingWithoutHumidity() {
        var h = HumidityTracker()
        h.update(with: ["ams": ["ams": [["id": "0", "humidity": "0", "humidity_raw": "0"]]]])
        XCTAssertNil(h.wettest)
    }

    @MainActor func testReadingsFollowSettingsAndPrinter() {
        let p = Printer(live: false), keys = ["showNozzle", "showBed", "showChamber", "showHumidity", "modelChoice"]
        defer { keys.forEach { UserDefaults.standard.removeObject(forKey: $0) } }
        p.modelChoice = "p1s"
        XCTAssertEqual(p.readings, [.nozzle, .bed])
        p.humidity.update(with: ["ams": ["ams": [["id": "0", "humidity": "4"]]]])
        XCTAssertEqual(p.readings, [.nozzle, .bed, .humidity])
        p.modelChoice = "x1c"
        XCTAssertEqual(p.readings, [.nozzle, .bed, .chamber, .humidity])
        p.showNozzle = false; p.showChamber = false
        XCTAssertEqual(p.readings, [.bed, .humidity])
    }
}
