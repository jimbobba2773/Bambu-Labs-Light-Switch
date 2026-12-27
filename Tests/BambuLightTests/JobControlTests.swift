import XCTest
@testable import BambuLight

final class JobControlTests: XCTestCase {
    func testWaitsForThePrinterToAct() {
        var c = JobControlState()
        c.request(.pause)
        c.update(with: ["command": "pause", "result": "success"], phase: .printing)
        XCTAssertEqual(c.pending, .pause)
        c.update(with: [:], phase: .paused)
        XCTAssertNil(c.pending); XCTAssertNil(c.refused)
        c.request(.resume)
        c.update(with: [:], phase: .paused)
        XCTAssertEqual(c.pending, .resume)
        c.update(with: [:], phase: .printing)
        XCTAssertNil(c.pending)
        c.request(.stop)
        c.update(with: [:], phase: .paused)
        XCTAssertEqual(c.pending, .stop)
        c.update(with: [:], phase: .failed)
        XCTAssertNil(c.pending)
    }

    func testRefusal() {
        var c = JobControlState()
        c.request(.stop)
        c.update(with: ["command": "pause", "result": "fail"], phase: .printing)      // answer to something else
        XCTAssertEqual(c.pending, .stop)
        c.update(with: ["command": "stop", "result": "FAILED"], phase: .printing)
        XCTAssertEqual(c.refused, .stop); XCTAssertNil(c.pending)
        c.giveUp()
        XCTAssertEqual(c.refused, .stop)
    }

    @MainActor func testOnlyCommandsThatMakeSense() {
        let p = Printer(live: false)
        func allowed() -> [JobCommand] { [.pause, .resume, .stop].filter(p.canSend) }
        p.gcodeState = "RUNNING"
        XCTAssertEqual(allowed(), [])          // not connected
        p.connected = true
        XCTAssertEqual(allowed(), [.pause, .stop])
        p.gcodeState = "PAUSE"; XCTAssertEqual(allowed(), [.resume, .stop])
        p.gcodeState = "PREPARE"; XCTAssertEqual(allowed(), [.stop])
        p.gcodeState = "FINISH"; XCTAssertEqual(allowed(), [])
        p.gcodeState = "RUNNING"; p.control(.pause)
        XCTAssertEqual(p.control.pending, .pause)
        XCTAssertEqual(allowed(), [])          // one at a time
    }

    /// Minimising and restoring the desktop window ends where it started, and the top edge stays put.
    @MainActor func testDesktopWindowResizing() {
        let start = NSRect(x: 50, y: 100, width: 500, height: 800)
        let small = DesktopWindow.resized(start, by: -236, minimum: Layout.compactMinimum)
        XCTAssertEqual(small, NSRect(x: 50, y: 336, width: 500, height: 564))
        XCTAssertEqual(DesktopWindow.resized(small, by: 236, minimum: Layout.size), start)
        XCTAssertEqual(DesktopWindow.resized(NSRect(x: 0, y: 0, width: 320, height: 250), by: 236, minimum: Layout.size).size, Layout.size)
    }
}
