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

    func testWideLayout() {
        XCTAssertFalse(Layout.isWide(Layout.size))
        XCTAssertFalse(Layout.isWide(CGSize(width: 700, height: 800)))
        XCTAssertTrue(Layout.isWide(CGSize(width: 900, height: 600)))
        XCTAssertTrue(Layout.isWide(CGSize(width: 700, height: 400)))
        // A low window has to stay wide, and a narrow one tall.
        XCTAssertEqual(Layout.fitted(CGSize(width: 500, height: 400), from: CGSize(width: 800, height: 400)), CGSize(width: 700, height: 400))
        XCTAssertEqual(Layout.fitted(CGSize(width: 500, height: 400), from: CGSize(width: 500, height: 640)), CGSize(width: 500, height: 620))
        XCTAssertEqual(Layout.fitted(CGSize(width: 100, height: 100), from: CGSize(width: 900, height: 700)), CGSize(width: 700, height: 370))
        // The side panel never gets smaller than its normal size, or too big for the room it has.
        XCTAssertEqual(Layout.sideScale(side: 360, height: 316, details: 290), 1)
        XCTAssertEqual(Layout.sideScale(side: 540, height: 1000, details: 290), 1.5)
        XCTAssertEqual(Layout.sideScale(side: 540, height: 348, details: 290), 1.2, accuracy: 0.001)
    }

    @MainActor func testMenuHasEditingShortcuts() {
        let keys = BambuLightApp.mainMenu().items.compactMap(\.submenu).flatMap(\.items).map(\.keyEquivalent)
        for k in ["x", "c", "v", "a", "w", "q"] { XCTAssertTrue(keys.contains(k), k) }
    }
}
