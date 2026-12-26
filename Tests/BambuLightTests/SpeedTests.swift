import XCTest
@testable import BambuLight

final class SpeedTests: XCTestCase {
    func testShowsNewSpeedUntilConfirmed() {
        var s = SpeedState()
        XCTAssertNil(s.shown)
        s.update(with: ["spd_lvl": 2])
        s.request(.sport)
        XCTAssertEqual(s.shown, .sport)
        s.update(with: ["spd_lvl": 2])                                   // a report sent before the change
        XCTAssertEqual(s.shown, .sport)
        s.update(with: ["command": "print_speed", "result": "success"])
        XCTAssertFalse(s.refused)
        s.update(with: ["spd_lvl": 3])
        XCTAssertNil(s.pending); XCTAssertEqual(s.shown, .sport)
        s.giveUp()                                                       // late timeout after confirmation
        XCTAssertFalse(s.refused); XCTAssertEqual(s.shown, .sport)
    }

    func testRefusalGoesBack() {
        var s = SpeedState()
        s.update(with: ["spd_lvl": 1])
        s.request(.ludicrous)
        s.update(with: ["command": "print_speed", "result": "failed"])
        XCTAssertTrue(s.refused); XCTAssertEqual(s.shown, .silent)
        s.request(.standard)
        XCTAssertFalse(s.refused)
    }

    @MainActor func testOnlyWhileAJobIsRunning() {
        let p = Printer(live: false)
        p.speed.update(with: ["spd_lvl": 2]); p.connected = true
        for (state, allowed) in [("RUNNING", true), ("PAUSE", true), ("FINISH", false), ("IDLE", false)] {
            p.gcodeState = state
            XCTAssertEqual(p.canChangeSpeed, allowed, state)
        }
        p.setSpeed(.sport)
        XCTAssertNil(p.speed.pending)
    }
}
