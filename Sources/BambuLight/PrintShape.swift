import AppKit
import SceneKit

/// A print model ready to draw: one extruded outline per slab, centred and scaled to fill the plate nicely.
final class PrintShape {
    struct Slab {
        let top: Double                 // scene units above the plate
        let geometry: SCNGeometry
        let centre: Double
        let route: [SIMD2<Double>]      // the outlines joined up, for the nozzle to follow
        let length: Double
    }
    let slabs: [Slab]
    let height: Double

    /// Largest footprint and height in scene units (the plate is about 2.6 across).
    private static let footprint = 1.75, tallest = 1.5

    init?(_ model: PrintModel) {
        let (lo, hi) = model.bounds
        let size = hi - lo
        let widest = Double(max(size.x, size.y))
        guard widest > 0, widest.isFinite, model.height > 0 else { return nil }
        let scale = min(Self.footprint / widest, Self.tallest / Double(model.height))
        let mid = (lo + hi) / 2
        slabs = model.slabs.map { s in
            // Scene z runs towards the viewer; the printer's y runs away. The extruded shape is laid flat to match.
            let loops = s.loops.map { $0.map { SIMD2<Double>(Double($0.x - mid.x), Double($0.y - mid.y)) * scale } }
            let path = NSBezierPath()
            path.windingRule = .evenOdd
            path.flatness = 0.01
            for l in loops {
                path.move(to: NSPoint(x: l[0].x, y: l[0].y))
                for p in l.dropFirst() { path.line(to: NSPoint(x: p.x, y: p.y)) }
                path.close()
            }
            let bottom = Double(s.bottom) * scale, top = Double(s.top) * scale
            let g = SCNShape(path: path, extrusionDepth: CGFloat(top - bottom))
            let route = loops.flatMap { $0 + [$0[0]] }.map { SIMD2($0.x, -$0.y) }
            var length = 0.0
            for i in 1..<max(route.count, 1) where route.count > 1 { length += simd_distance(route[i - 1], route[i]) }
            return Slab(top: top, geometry: g, centre: (top + bottom) / 2, route: route, length: length)
        }
        height = Double(model.height) * scale
    }

    /// The slab being printed when the part has grown to `h`.
    func slab(at h: Double) -> Int { slabs.firstIndex { $0.top >= h - 1e-6 } ?? slabs.count - 1 }
}
