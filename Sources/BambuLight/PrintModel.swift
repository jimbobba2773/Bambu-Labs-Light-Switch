import Foundation

/// A rough 3D shape of a print, as stacked outlines. Coordinates are millimetres on the build plate.
struct PrintModel: Equatable {
    struct Slab: Equatable {
        var bottom: Float
        var top: Float
        var loops: [[SIMD2<Float>]]
    }
    var slabs: [Slab]

    var height: Float { slabs.last?.top ?? 0 }
    /// Smallest and largest X and Y over every outline.
    var bounds: (min: SIMD2<Float>, max: SIMD2<Float>) {
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for s in slabs { for l in s.loops { for p in l { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) } } }
        return (lo, hi)
    }
}

/// Reads the outer walls out of sliced G-code from Bambu Studio or Orca Slicer. Feed it the file in pieces of any size.
/// Only a limited number of evenly spaced layers is kept, so tall prints stay cheap to draw.
struct GCodeOutlines {
    static let maxSlabs = 100

    private struct Layer { var z: Float; var loops: [[SIMD2<Float>]] = [] }
    private var kept: [Layer] = []
    private var layer: Layer?
    private var layerIndex = 0
    private var stride = 1

    private var line: [UInt8] = []
    private var at = SIMD2<Float>(0, 0)
    private var e: Float = 0
    private var relativeE = true, relativeXY = false
    private var outer = false           // the current feature is an outer wall
    private var path: [SIMD2<Float>] = []
    private var pathIsOuter = false

    mutating func feed(_ bytes: UnsafeRawBufferPointer) {
        for b in bytes {
            if b == 10 { parseLine(); line.removeAll(keepingCapacity: true) }
            else if line.count < 512 { line.append(b) }
        }
    }

    mutating func finish() -> PrintModel? {
        parseLine(); line = []
        endLayer()
        let solid = kept.filter { !$0.loops.isEmpty }
        guard !solid.isEmpty else { return nil }
        var slabs: [PrintModel.Slab] = []
        for (i, l) in solid.enumerated() {
            // Each kept layer reaches down to the one below, standing in for the layers skipped between them.
            let top = i == solid.count - 1 ? max(l.z, lastSolidZ) : l.z
            slabs.append(.init(bottom: slabs.last?.top ?? 0, top: top, loops: l.loops))
        }
        return PrintModel(slabs: slabs.filter { $0.top > $0.bottom })
    }
    private var lastSolidZ: Float = 0

    // MARK: Lines

    private mutating func parseLine() {
        guard let first = line.first else { return }
        if first == UInt8(ascii: ";") { comment(); return }
        guard first == UInt8(ascii: "G") || first == UInt8(ascii: "M") else { return }
        var i = 1
        guard let code = Self.number(line, &i) else { return }
        if first == UInt8(ascii: "M") {
            if code == 82 { relativeE = false } else if code == 83 { relativeE = true }
            return
        }
        switch code {
        case 0, 1, 2, 3: move(Int(code), from: i)
        case 90: relativeXY = false
        case 91: relativeXY = true
        case 92:
            while i < line.count {
                let c = line[i]; i += 1
                if c == UInt8(ascii: ";") { break }
                if c == UInt8(ascii: "E"), let v = Self.number(line, &i) { e = v }
            }
        default: break
        }
    }

    private mutating func move(_ code: Int, from start: Int) {
        var i = start, x: Float?, y: Float?, de: Float?, ci: Float = 0, cj: Float = 0
        while i < line.count {
            let c = line[i]; i += 1
            if c == UInt8(ascii: ";") { break }
            switch c {
            case UInt8(ascii: "X"): x = Self.number(line, &i)
            case UInt8(ascii: "Y"): y = Self.number(line, &i)
            case UInt8(ascii: "E"): de = Self.number(line, &i)
            case UInt8(ascii: "I"): ci = Self.number(line, &i) ?? 0
            case UInt8(ascii: "J"): cj = Self.number(line, &i) ?? 0
            default: break
            }
        }
        var extruded: Float = 0
        if let v = de { extruded = relativeE ? v : v - e; e = relativeE ? e + v : v }
        guard x != nil || y != nil else { return }
        let from = at
        at = relativeXY ? from + SIMD2(x ?? 0, y ?? 0) : SIMD2(x ?? from.x, y ?? from.y)
        guard extruded > 0, layer != nil else { endPath(); return }
        if path.isEmpty { path = [from] }
        if outer { pathIsOuter = true }
        if code >= 2 { arc(from: from, to: at, centre: from + SIMD2(ci, cj), clockwise: code == 2) }
        path.append(at)
    }

    private mutating func arc(from a: SIMD2<Float>, to b: SIMD2<Float>, centre c: SIMD2<Float>, clockwise: Bool) {
        let r = a - c, radius = (r * r).sum().squareRoot()
        guard radius > 0.01, radius < 10_000 else { return }
        let start = atan2(r.y, r.x)
        var sweep = atan2(b.y - c.y, b.x - c.x) - start
        if clockwise { while sweep >= -1e-5 { sweep -= 2 * .pi } } else { while sweep <= 1e-5 { sweep += 2 * .pi } }
        let steps = min(64, max(1, Int(abs(sweep) / 0.2)))
        for k in 1..<max(steps, 2) where steps > 1 {
            let t = start + sweep * Float(k) / Float(steps)
            path.append(c + SIMD2(cos(t), sin(t)) * radius)
        }
    }

    private mutating func comment() {
        func value(_ prefix: StaticString) -> Substring? {
            let n = prefix.utf8CodeUnitCount
            guard line.count >= n, memcmp(line, prefix.utf8Start, n) == 0 else { return nil }
            return Substring(decoding: line[n...], as: UTF8.self)
        }
        if let f = value("; FEATURE:") ?? value(";TYPE:") {
            let name = f.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            outer = name == "outer wall" || name == "external perimeter"
        } else if let z = (value("; Z_HEIGHT:") ?? value(";Z:")).flatMap({ Float($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
            endLayer()
            layer = Layer(z: z)
        }
    }

    // MARK: Collecting

    private mutating func endPath() {
        defer { path.removeAll(keepingCapacity: true); pathIsOuter = false }
        guard pathIsOuter, path.count >= 3 else { return }
        let loop = Self.simplified(path)
        if loop.count >= 3 { layer?.loops.append(loop) }
    }

    private mutating func endLayer() {
        endPath()
        guard let l = layer else { return }
        layer = nil
        if !l.loops.isEmpty { lastSolidZ = max(lastSolidZ, l.z) }
        if layerIndex % stride == 0 { kept.append(l) }
        layerIndex += 1
        if kept.count > Self.maxSlabs {
            kept = kept.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            stride *= 2
        }
    }

    /// Ramer–Douglas–Peucker: drops points that change the outline by less than `tolerance` mm.
    static func simplified(_ p: [SIMD2<Float>], tolerance: Float = 0.12) -> [SIMD2<Float>] {
        var pts = p
        if let a = pts.first, let b = pts.last, pts.count > 3, ((a - b) * (a - b)).sum() < 0.25 { pts.removeLast() }   // closed loop
        guard pts.count > 3 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b - a > 1 else { continue }
            let d = pts[b] - pts[a], len = (d * d).sum().squareRoot()
            var worst: Float = 0, at = a
            for i in (a + 1)..<b {
                let v = pts[i] - pts[a]
                let dist = len < 1e-4 ? (v * v).sum().squareRoot() : abs(v.x * d.y - v.y * d.x) / len
                if dist > worst { worst = dist; at = i }
            }
            if worst > tolerance { keep[at] = true; stack.append((a, at)); stack.append((at, b)) }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    /// Plain decimal number starting at `i` (G-code has no exponents). Much faster than going through String.
    private static func number(_ s: [UInt8], _ i: inout Int) -> Float? {
        var sign: Double = 1, value = 0.0, scale = 1.0, digits = false, point = false
        if i < s.count, s[i] == 45 || s[i] == 43 { if s[i] == 45 { sign = -1 }; i += 1 }
        while i < s.count {
            let c = s[i]
            if c >= 48, c <= 57 { digits = true; value = value * 10 + Double(c - 48); if point { scale *= 10 } }
            else if c == 46, !point { point = true }
            else { break }
            i += 1
        }
        return digits ? Float(sign * value / scale) : nil
    }
}
