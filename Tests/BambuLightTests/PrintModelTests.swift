import XCTest
@testable import BambuLight

final class PrintModelTests: XCTestCase {
    private func parse(_ g: String, chunk: Int = 7) -> PrintModel? {
        var p = GCodeOutlines()
        let bytes = Array(g.utf8)
        for i in stride(from: 0, to: bytes.count, by: chunk) {     // small pieces, so lines are split between feeds
            Array(bytes[i..<min(i + chunk, bytes.count)]).withUnsafeBytes { p.feed($0) }
        }
        return p.finish()
    }
    private func square(_ feature: String, z: Double, size: Double = 10) -> String {
        "; Z_HEIGHT: \(z)\n; FEATURE: \(feature)\nG1 X0 Y0 F900\nG1 X\(size) Y0 E1\nG1 X\(size) Y\(size) E1\nG1 X0 Y\(size) E1\nG1 X0 Y0 E1\nG1 X5 Y5 E-.5\n"
    }

    func testKeepsOnlyOuterWalls() throws {
        let m = try XCTUnwrap(parse("G1 X50 Y50 E9\n" + square("Outer wall", z: 0.2) + "; FEATURE: Support\nG1 X90 Y90\nG1 X99 Y90 E1\nG1 X99 Y99 E1\nG1 X90 Y90 E1\n" + square("Outer wall", z: 0.4)))
        XCTAssertEqual(m.slabs.count, 2)
        XCTAssertEqual(m.slabs[0].loops, [[[0, 0], [10, 0], [10, 10], [0, 10]]])
        XCTAssertEqual(m.height, 0.4, accuracy: 1e-5)
        XCTAssertEqual(m.bounds.max, [10, 10])
    }

    func testAbsoluteExtrusionAndArcs() throws {
        let m = try XCTUnwrap(parse("M82\nG92 E0\n;Z:0.3\n;TYPE:Outer wall\nG1 X10 Y0\nG3 X-10 Y0 I-10 J0 E1\nG3 X10 Y0 I10 J0 E2\nG1 X0 Y0 E1.5\n"))
        let loop = try XCTUnwrap(m.slabs.first?.loops.first)
        XCTAssertGreaterThan(loop.count, 12)
        for p in loop { XCTAssertEqual((p * p).sum().squareRoot(), 10, accuracy: 0.01) }
    }

    func testTallPrintsAreThinnedButKeepTheirHeight() throws {
        let m = try XCTUnwrap(parse((1...950).map { square("Outer wall", z: Double($0) * 0.2) }.joined(), chunk: 4096))
        XCTAssertLessThanOrEqual(m.slabs.count, GCodeOutlines.maxSlabs)
        XCTAssertEqual(m.height, 190, accuracy: 0.01)
        XCTAssertEqual(m.slabs.first?.bottom, 0)
        for (a, b) in zip(m.slabs, m.slabs.dropFirst()) { XCTAssertEqual(a.top, b.bottom) }
    }

    func testRubbishGivesNoModel() {
        XCTAssertNil(parse("hello\nG1 X Y\n; FEATURE: Outer wall\n"))
        XCTAssertNil(ZipArchive(Data([1, 2, 3])))
        XCTAssertNil(PrintFile.outlines(in: Data(repeating: 0x50, count: 5000), plate: 1))
    }

    /// `zip` of Metadata/plate_1.gcode, made here with the system tool.
    func testReadsPlateFromZip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Metadata"), withIntermediateDirectories: true)
        let gcode = (1...40).map { square("Outer wall", z: Double($0) * 0.2) }.joined()
        try gcode.write(to: dir.appendingPathComponent("Metadata/plate_1.gcode"), atomically: true, encoding: .utf8)
        let p = Process(); p.currentDirectoryURL = dir
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-qr", "a.3mf", "Metadata"]
        try p.run(); p.waitUntilExit()
        let data = try Data(contentsOf: dir.appendingPathComponent("a.3mf"))
        XCTAssertEqual(PrintFile.outlines(in: data, plate: nil)?.slabs.count, 40)
        for cut in [30, data.count / 2, data.count - 5] { XCTAssertNil(PrintFile.outlines(in: data.prefix(cut), plate: nil)) }
    }

    func testFindsTheFile() {
        let names = ["/cache/other.3mf", "Desk_organiser v3.gcode.3mf", "Desk organiser v3.png"]
        XCTAssertEqual(PrintFile.bestMatch(names, name: "Desk organiser v3", file: "/data/Metadata/plate_1.gcode"), "Desk_organiser v3.gcode.3mf")
        XCTAssertEqual(PrintFile.bestMatch(names, name: "", file: "other.3mf"), "other.3mf")
        XCTAssertNil(PrintFile.bestMatch(names, name: "Vase", file: ""))
        XCTAssertNil(PrintFile.bestMatch(names, name: "", file: ""))
        XCTAssertEqual(PrintFile.plate(in: "/data/Metadata/plate_12.gcode"), 12)
        XCTAssertNil(PrintFile.plate(in: "thing.3mf"))
    }

    func testShapeFitsThePlate() throws {
        let s = try XCTUnwrap(PrintShape(try XCTUnwrap(parse(square("Outer wall", z: 100, size: 200)))))
        XCTAssertLessThanOrEqual(s.height, 1.5)
        for p in s.slabs[0].route { XCTAssertLessThanOrEqual(max(abs(p.x), abs(p.y)), 0.9) }
    }

    func testTruncatedCertificateIsRejected() {
        XCTAssertNil(PrintFile.publicKeyInfo(Data()))
        XCTAssertNil(PrintFile.publicKeyInfo(Data([0x30, 0x82, 0x01])))
        XCTAssertNil(PrintFile.publicKeyInfo(Data([0x30, 0x03, 0x30, 0x01, 0xA0])))
    }
}

final class WhatsNewTests: XCTestCase {
    /// Every released version needs its in-app notes.
    func testNewestChangelogVersionHasNotes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../CHANGELOG.md")
        let heading = try XCTUnwrap(String(contentsOf: url, encoding: .utf8).split(separator: "\n").first { $0.hasPrefix("## [") && !$0.contains("Unreleased") })
        let version = String(heading.dropFirst(4).prefix { $0 != "]" })
        XCTAssertNotNil(WhatsNew.entry(for: version), "Add a What’s New entry for \(version)")
    }

    func testLikelyFiles() {
        XCTAssertEqual(PrintFile.likelyFiles(name: "Box", file: "/data/Metadata/plate_1.gcode"),
                       ["/cache/Box.gcode.3mf", "/cache/Box.3mf", "/Box.gcode.3mf", "/Box.3mf"])
        XCTAssertEqual(PrintFile.likelyFiles(name: "Box.3mf", file: "Box.3mf"), ["/cache/Box.3mf", "/Box.3mf"])
        XCTAssertEqual(PrintFile.likelyFiles(name: "", file: ""), [])
        XCTAssertEqual(PrintFile.likelyFiles(name: "../x", file: ""), [])
    }

    func testShowsOncePerVersion() {
        XCTAssertTrue(WhatsNew.shouldShow(lastSeen: "", current: "2.0.0"))
        XCTAssertFalse(WhatsNew.shouldShow(lastSeen: "2.0.0", current: "2.0.0"))
        XCTAssertFalse(WhatsNew.shouldShow(lastSeen: "", current: "0.0.0-dev"))
    }
}
