import XCTest
@testable import BambuLight

final class JobTests: XCTestCase {
    func testPhases() {
        XCTAssertEqual(JobPhase(gcodeState: ""), .idle)
        XCTAssertEqual(JobPhase(gcodeState: "RUNNING"), .printing)
        XCTAssertEqual(JobPhase(gcodeState: "PAUSE"), .paused)
        XCTAssertEqual(JobPhase(gcodeState: "FINISH"), .finished)
        XCTAssertEqual(JobPhase(gcodeState: "SOMETHING_NEW"), .idle)
        XCTAssertTrue(JobPhase.paused.isActive)
        XCTAssertFalse(JobPhase.finished.isActive)
    }

    func testFilamentColourSurvivesPartialUpdates() {
        var f = FilamentTracker()
        XCTAssertNil(f.rgb)
        f.update(with: ["ams": ["ams": [["id": "1", "tray": [["id": "2", "tray_color": "FF0000FF"], ["id": "3", "tray_color": "00FF00FF"]]]]]])
        f.update(with: ["ams": ["tray_now": "6"]])   // unit 1, tray 2
        XCTAssertEqual(f.rgb?.r, 1); XCTAssertEqual(f.rgb?.g, 0)
        f.update(with: ["ams": ["tray_now": "7"]])
        XCTAssertEqual(f.rgb?.g, 1)
        f.update(with: ["nozzle_temper": 200])
        XCTAssertEqual(f.rgb?.g, 1)
    }

    func testExternalSpool() {
        var f = FilamentTracker()
        f.update(with: ["vt_tray": ["tray_color": "0000FFFF"]])
        XCTAssertEqual(f.rgb?.b, 1)
        f.update(with: ["ams": ["tray_now": "254"]])
        XCTAssertEqual(f.rgb?.b, 1)
        f.update(with: ["ams": ["tray_now": "255"]])   // nothing loaded
        XCTAssertNil(f.rgb)
    }

    func testBadColoursAreIgnored() {
        XCTAssertNil(FilamentTracker.parse("00000000"))
        XCTAssertNil(FilamentTracker.parse("red"))
        XCTAssertNil(FilamentTracker.parse("ZZZZZZFF"))
    }

    func testDuration() {
        XCTAssertEqual(durationText(minutes: 12), "12m")
        XCTAssertEqual(durationText(minutes: 95), "1h 35m")
    }
}
