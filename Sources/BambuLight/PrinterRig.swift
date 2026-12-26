import SceneKit
import AppKit

/// Procedural 3D model of the printer (units ≈ decimetres). Enclosed models are drawn as a P1S and the A1 series as an open
/// frame. The chamber light really lights the interior, and while a job runs the print grows layer by layer in its
/// filament colour with the nozzle following the outline.
final class PrinterRig {
    let scene = SCNScene()
    let camera = SCNNode()

    struct State: Equatable {
        var lightOn = false
        var nozzleHeat = 0.0        // 0–1
        var bedHeat = 0.0           // 0–1
        var progress: Double?       // 0–1 of the part on the bed; nil when the bed is empty
        var moving = false
        var filament = SIMD3<Double>(0.03, 0.56, 0.44)
    }

    private let openFrame: Bool
    private let mini: Bool
    private var state: State?
    private var shape: PrintShape?
    private var slabNodes: [SCNNode] = []
    /// Off when the user prefers reduced motion.
    var replays = false

    private let body = SCNNode()        // everything that turns when the user drags
    private let bed = SCNNode()
    private let gantry = SCNNode()
    private let head = SCNNode()
    private let part = SCNNode()
    private let nozzleGlow = SCNNode()
    private let lamp = SCNNode()
    private let bounce = SCNNode()
    private let ledMat = SCNMaterial()
    private let nozzleMat = SCNMaterial()
    private let plateMat = SCNMaterial()
    private let glassMat = SCNMaterial()
    private let partMat = SCNMaterial()

    /// Height of the nozzle tip below the gantry.
    private static let tipDrop: CGFloat = 0.52

    init(model: PrinterModel = .p1s) {
        openFrame = model.isOpenFrame
        mini = model == .a1mini
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = Self.studio
        scene.lightingEnvironment.intensity = 1.15
        scene.rootNode.addChildNode(body)

        buildMaterials()
        if openFrame { buildOpenFrame() } else { buildEnclosure() }
        buildMotion()
        buildLights()
        buildGround()
        buildCamera()
        update(State(), animated: false)
    }

    // MARK: State

    func update(_ s: State, animated: Bool = true) {
        guard s != state else { return }
        let old = state
        state = s
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        lamp.light?.intensity = s.lightOn ? (openFrame ? 95 : 170) : 0
        bounce.light?.intensity = s.lightOn ? (openFrame ? 24 : 40) : 0
        ledMat.emission.contents = s.lightOn ? NSColor(red: 1, green: 0.97, blue: 0.9, alpha: 1) : NSColor(white: 0.05, alpha: 1)
        glassMat.transparency = s.lightOn ? 0.10 : 0.42
        nozzleMat.emission.intensity = CGFloat(s.nozzleHeat) * 1.5
        nozzleGlow.opacity = CGFloat(s.nozzleHeat) * 0.85
        plateMat.emission.intensity = CGFloat(s.bedHeat) * 0.22
        // Darker base colour under the light, so bright filament keeps its hue instead of clipping
        let tone = s.lightOn ? 0.5 : 1.0
        partMat.diffuse.contents = NSColor(srgbRed: s.filament.x * tone, green: s.filament.y * tone, blue: s.filament.z * tone, alpha: 1)
        placeAxes(s.progress)
        SCNTransaction.commit()

        if old == nil || old?.progress != s.progress { buildPart(s) }
        if old == nil || old?.moving != s.moving || old?.progress != s.progress { startMotion(s) }
    }

    /// Uses the real shape of the current print, or the stand-in vase when nil.
    func setShape(_ s: PrintShape?) {
        guard s !== shape else { return }
        shape = s
        slabNodes.forEach { $0.removeFromParentNode() }
        slabNodes = (s?.slabs ?? []).map { slab in
            slab.geometry.materials = [partMat]
            let n = SCNNode(geometry: slab.geometry)
            n.eulerAngles.x = -.pi / 2
            n.position.y = CGFloat(slab.centre)
            part.addChildNode(n)
            return n
        }
        guard let state else { return }
        placeAxes(state.progress)
        buildPart(state)
        startMotion(state)
        replay()
    }

    /// Builds the part up from the plate to where it is now, like a time-lapse.
    func replay() {
        guard replays, shape != nil, let now = state?.progress, now > 0.02 else { return }
        let duration = 1.6
        part.runAction(.sequence([
            .customAction(duration: duration) { [weak self] _, t in
                let x = min(Double(t) / duration, 1)
                self?.reveal(now * (1 - pow(1 - x, 2)))
            },
            .run { [weak self] _ in self?.reveal(self?.state?.progress ?? 0) },
        ]), forKey: "replay")
    }

    private func reveal(_ progress: Double) {
        guard let shape else { return }
        let current = progress > 0.002 ? shape.slab(at: progress * shape.height) : -1
        for (i, n) in slabNodes.enumerated() { n.isHidden = i > current }
    }

    /// Turns the printer, in radians, while the user drags it.
    func turn(_ angle: CGFloat, settle: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = settle ? 0.6 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        body.eulerAngles.y = angle
        SCNTransaction.commit()
    }

    // MARK: Motion

    private var bedScale: CGFloat { mini ? 0.82 : 1 }
    private var partHeight: CGFloat { shape.map { CGFloat($0.height) } ?? (openFrame ? 1.35 : 1.55) }

    /// Enclosed printers lower the bed as the part grows; bed slingers raise the gantry instead.
    private func placeAxes(_ progress: Double?) {
        let grown = CGFloat(progress ?? 0.55) * partHeight + 0.03
        if openFrame {
            bed.position.y = 0.78
            gantry.position.y = 0.78 + grown + Self.tipDrop
        } else {
            gantry.position.y = 3.12
            bed.position.y = 3.12 - Self.tipDrop - grown
        }
    }

    /// Follows the outline of the layer being printed. The bed moves front to back on bed slingers, the gantry on the others.
    private func startMotion(_ s: State) {
        head.removeAllActions()
        let depth = openFrame ? bed : gantry
        guard s.moving, let progress = s.progress else {
            SCNTransaction.begin(); SCNTransaction.animationDuration = 0.5
            let parked = s.progress != nil
            // Park clear of a finished part, so it can be seen.
            head.position.x = parked ? (openFrame ? -1.1 : -1.15) * bedScale : 0.1
            depth.position.z = openFrame ? 0.25 : (parked ? -0.9 : 0)
            SCNTransaction.commit()
            return
        }
        let bedSlinger = openFrame
        if let shape {
            follow(shape.slabs[shape.slab(at: progress * shape.height)], depth: depth)
            return
        }
        let duration = 5.0
        let trace = SCNAction.customAction(duration: duration) { node, t in
            let a = Double(t) / duration * 2 * .pi
            let r = Self.radius(at: progress, angle: a)
            node.position.x = CGFloat(r * cos(a))
            depth.position.z = CGFloat(r * sin(a)) * (bedSlinger ? -1 : 1)
        }
        head.runAction(.repeatForever(trace))
    }

    /// Runs the nozzle round the outlines of one slab at a steady pace.
    private func follow(_ slab: PrintShape.Slab, depth: SCNNode) {
        let route = slab.route
        guard route.count > 1, slab.length > 0 else { return }
        var along = [0.0]
        for i in 1..<route.count { along.append(along[i - 1] + simd_distance(route[i - 1], route[i])) }
        let duration = min(max(slab.length / 1.1, 2.5), 20), side: Double = openFrame ? -1 : 1
        var i = 1
        head.runAction(.repeatForever(.customAction(duration: duration) { node, t in
            let d = min(Double(t) / duration, 1) * slab.length
            if along[i - 1] > d { i = 1 }
            while i < along.count - 1, along[i] < d { i += 1 }
            let gap = along[i] - along[i - 1]
            let p = route[i - 1] + (route[i] - route[i - 1]) * (gap > 0 ? min((d - along[i - 1]) / gap, 1) : 0)
            node.position.x = CGFloat(p.x)
            depth.position.z = CGFloat(p.y * side)
        }))
    }

    // MARK: The print

    /// Outline of the printed vase: a soft, twisting eight-lobed curve.
    private static func radius(at t: Double, angle: Double) -> Double {
        let profile = 0.40 + 0.17 * sin(t * 3.7 + 0.35) + 0.10 * t * t
        return profile * (1 + 0.075 * cos(8 * angle + t * 4.2))
    }

    private func buildPart(_ s: State) {
        if shape != nil {
            part.geometry = nil
            if part.action(forKey: "replay") == nil { reveal(s.progress ?? 0) }
            return
        }
        guard let progress = s.progress, progress > 0.004 else { part.geometry = nil; return }
        let sides = 128, rings = max(2, Int(progress * 56) + 1)
        var points: [SCNVector3] = [], normals: [SCNVector3] = [], index: [Int32] = []
        func point(_ t: Double, _ a: Double) -> SIMD3<Double> {
            let r = Self.radius(at: t, angle: a)
            return SIMD3(r * cos(a), t * Double(partHeight), r * sin(a))
        }
        for i in 0..<rings {
            let t = progress * Double(i) / Double(rings - 1)
            for j in 0..<sides {
                let a = Double(j) / Double(sides) * 2 * .pi
                let p = point(t, a)
                let across = point(t, a + 0.01) - point(t, a - 0.01), up = point(t + 0.01, a) - point(t - 0.01, a)
                points.append(SCNVector3(p.x, p.y, p.z))
                normals.append(SCNVector3(simd_normalize(simd_cross(up, across))))
            }
        }
        for i in 0..<(rings - 1) { for j in 0..<sides {
            let a = Int32(i * sides + j), b = Int32(i * sides + (j + 1) % sides), c = a + Int32(sides), d = b + Int32(sides)
            index += [a, c, b, b, c, d]
        } }
        // Flat cap: the layer being printed
        let start = Int32(points.count)
        points.append(SCNVector3(0, CGFloat(progress) * partHeight, 0)); normals.append(SCNVector3(0, 1, 0))
        for j in 0..<sides { points.append(points[(rings - 1) * sides + j]); normals.append(SCNVector3(0, 1, 0)) }
        for j in 0..<sides { index += [start, start + 1 + Int32((j + 1) % sides), start + 1 + Int32(j)] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(normals: normals)],
                            elements: [SCNGeometryElement(indices: index, primitiveType: .triangles)])
        g.materials = [partMat]
        part.geometry = g
    }

    // MARK: Building blocks

    private func mat(_ color: NSColor, metal: CGFloat = 0.2, rough: CGFloat = 0.5) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metal
        m.roughness.contents = rough
        return m
    }

    @discardableResult
    private func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat,
                     _ m: SCNMaterial, chamfer: CGFloat = 0.03, in parent: SCNNode) -> SCNNode {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
        g.chamferSegmentCount = 6
        g.materials = [m]
        let n = SCNNode(geometry: g); n.position = SCNVector3(x, y, z)
        parent.addChildNode(n)
        return n
    }

    @discardableResult
    private func rod(_ r: CGFloat, _ len: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, axis: Character,
                     _ m: SCNMaterial, in parent: SCNNode) -> SCNNode {
        let g = SCNCylinder(radius: r, height: len); g.radialSegmentCount = 32; g.materials = [m]
        let n = SCNNode(geometry: g); n.position = SCNVector3(x, y, z)
        if axis == "x" { n.eulerAngles.z = .pi / 2 } else if axis == "z" { n.eulerAngles.x = .pi / 2 }
        parent.addChildNode(n)
        return n
    }

    private lazy var shell = mat(NSColor(white: 0.17, alpha: 1), metal: 0.45, rough: 0.38)
    private lazy var trim = mat(NSColor(white: 0.055, alpha: 1), metal: 0.3, rough: 0.5)
    private lazy var steel = mat(NSColor(white: 0.72, alpha: 1), metal: 1, rough: 0.24)
    private lazy var plastic = mat(NSColor(white: 0.10, alpha: 1), metal: 0.1, rough: 0.42)
    private lazy var accent = mat(NSColor(red: 0.04, green: 0.68, blue: 0.42, alpha: 1), metal: 0.1, rough: 0.35)

    private func buildMaterials() {
        glassMat.lightingModel = .blinn
        glassMat.diffuse.contents = NSColor(white: 0.02, alpha: 1)
        glassMat.specular.contents = NSColor(white: 0.9, alpha: 1)
        glassMat.shininess = 0.95
        glassMat.isDoubleSided = true
        glassMat.writesToDepthBuffer = false
        glassMat.transparencyMode = .singleLayer

        ledMat.lightingModel = .constant
        ledMat.diffuse.contents = NSColor(white: 0.12, alpha: 1)

        nozzleMat.lightingModel = .physicallyBased
        nozzleMat.diffuse.contents = NSColor(red: 0.75, green: 0.62, blue: 0.38, alpha: 1)
        nozzleMat.metalness.contents = 0.9; nozzleMat.roughness.contents = 0.3
        nozzleMat.emission.contents = NSColor(red: 1, green: 0.28, blue: 0.05, alpha: 1)

        // Gold textured PEI plate
        plateMat.lightingModel = .physicallyBased
        plateMat.diffuse.contents = NSColor(red: 0.60, green: 0.46, blue: 0.24, alpha: 1)
        plateMat.metalness.contents = 0.55; plateMat.roughness.contents = 0.62
        plateMat.emission.contents = NSColor(red: 1, green: 0.36, blue: 0.08, alpha: 1)

        partMat.lightingModel = .physicallyBased
        partMat.metalness.contents = 0.0; partMat.roughness.contents = 0.6
        partMat.isDoubleSided = true
    }

    /// The small front screen, lit like the real one.
    private func display(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) {
        box(0.86, 0.26, 0.05, x, y, z, trim, chamfer: 0.02, in: body)
        let m = SCNMaterial(); m.lightingModel = .constant
        m.diffuse.contents = NSImage(size: NSSize(width: 240, height: 64), flipped: false) { r in
            NSColor(red: 0.03, green: 0.09, blue: 0.08, alpha: 1).setFill(); r.fill()
            NSColor(red: 0.35, green: 0.95, blue: 0.70, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 14, y: 38, width: 92, height: 10), xRadius: 5, yRadius: 5).fill()
            NSBezierPath(roundedRect: NSRect(x: 14, y: 16, width: 150, height: 8), xRadius: 4, yRadius: 4).fill()
            NSBezierPath(ovalIn: NSRect(x: 192, y: 16, width: 32, height: 32)).fill()
            return true
        }
        let p = SCNPlane(width: 0.74, height: 0.18); p.cornerRadius = 0.02; p.materials = [m]
        let n = SCNNode(geometry: p); n.position = SCNVector3(x, y, z + 0.027)
        body.addChildNode(n)
    }

    private func pane(_ w: CGFloat, _ h: CGFloat, at p: SCNVector3, tilt: CGFloat = 0, order: Int) {
        let g = SCNPlane(width: w, height: h); g.materials = [glassMat]
        let n = SCNNode(geometry: g); n.position = p; n.eulerAngles.x = tilt; n.renderingOrder = order; n.castsShadow = false
        body.addChildNode(n)
        // A soft diagonal sheen, so it reads as glass
        let sheen = SCNMaterial(); sheen.lightingModel = .constant
        sheen.diffuse.contents = Self.sheen; sheen.writesToDepthBuffer = false; sheen.isDoubleSided = true
        let s = SCNPlane(width: w, height: h); s.materials = [sheen]
        let sn = SCNNode(geometry: s); sn.position = p; sn.eulerAngles.x = tilt; sn.renderingOrder = order + 1; sn.castsShadow = false
        body.addChildNode(sn)
    }

    // MARK: Printers

    private func buildEnclosure() {
        let W: CGFloat = 3.9, D: CGFloat = 3.9, half = W / 2
        let lining = mat(NSColor(white: 0.34, alpha: 1), metal: 0.0, rough: 0.8)

        box(W, 0.46, D, 0, 0.31, 0, shell, chamfer: 0.12, in: body)
        for sx: CGFloat in [-1, 1] { for sz: CGFloat in [-1, 1] {
            box(0.42, 0.1, 0.42, sx * 1.55, 0.05, sz * 1.55, trim, chamfer: 0.03, in: body)                 // feet
            box(0.24, 3.4, 0.24, sx * (half - 0.12), 2.2, sz * (D / 2 - 0.12), shell, chamfer: 0.06, in: body)   // pillars
        } }
        // Top frame around the glass lid
        for sz: CGFloat in [-1, 1] { box(W, 0.34, 0.30, 0, 3.90, sz * (D / 2 - 0.15), shell, chamfer: 0.09, in: body) }
        for sx: CGFloat in [-1, 1] { box(0.30, 0.34, D - 0.2, sx * (half - 0.15), 3.90, 0, shell, chamfer: 0.09, in: body) }
        pane(W - 0.5, D - 0.5, at: SCNVector3(0, 4.03, 0), tilt: -.pi / 2, order: 20)

        // Side and back panels, lined so the interior catches the light
        for sx: CGFloat in [-1, 1] {
            box(0.05, 3.3, D - 0.36, sx * (half - 0.05), 2.2, 0, shell, chamfer: 0.01, in: body)
            box(0.02, 3.24, D - 0.4, sx * (half - 0.09), 2.2, 0, lining, chamfer: 0, in: body)
            // Side vents
            for i in 0..<5 { box(0.02, 0.05, 1.1, sx * (half - 0.015), 1.0 + CGFloat(i) * 0.12, -0.7, trim, chamfer: 0.01, in: body) }
        }
        box(W - 0.36, 3.3, 0.05, 0, 2.2, -D / 2 + 0.05, shell, chamfer: 0.01, in: body)
        box(W - 0.4, 3.24, 0.02, 0, 2.2, -D / 2 + 0.09, lining, chamfer: 0, in: body)
        box(W - 0.4, 0.02, D - 0.4, 0, 0.55, 0, lining, chamfer: 0, in: body)
        // Chamber fan on the back wall
        let fan = SCNTorus(ringRadius: 0.36, pipeRadius: 0.035); fan.materials = [trim]
        let fn = SCNNode(geometry: fan); fn.position = SCNVector3(1.05, 1.6, -D / 2 + 0.12); fn.eulerAngles.x = .pi / 2
        body.addChildNode(fn)
        for i in 0..<3 {
            let blade = box(0.68, 0.03, 0.02, 1.05, 1.6, -D / 2 + 0.12, trim, chamfer: 0, in: body)
            blade.eulerAngles.z = CGFloat(i) * .pi / 3
        }

        // Glass door with its handle
        pane(W - 0.44, 3.2, at: SCNVector3(0, 2.15, D / 2 - 0.02), order: 30)
        box(0.09, 0.62, 0.10, half - 0.42, 2.2, D / 2 + 0.05, steel, chamfer: 0.045, in: body)
        display(-1.25, 3.90, D / 2 - 0.005)

        // LED strips under the top frame
        for sx: CGFloat in [-1, 1] { box(0.05, 0.03, 2.9, sx * 1.62, 3.71, 0, ledMat, chamfer: 0.01, in: body) }
        box(3.0, 0.03, 0.05, 0, 3.71, 1.62, ledMat, chamfer: 0.01, in: body)

        for sx: CGFloat in [-1, 1] {
            rod(0.055, 3.1, sx * 1.55, 2.1, -1.55, axis: "y", steel, in: body)      // Z screws
            rod(0.045, 3.3, sx * 1.66, 3.12, 0, axis: "z", steel, in: body)         // Y rods
        }
    }

    /// Half the distance between the two Z posts (open-frame models).
    private var postX: CGFloat { mini ? 1.45 : 1.8 }

    private func buildOpenFrame() {
        let s = bedScale
        box(3.7 * s, 0.42, 3.5 * s, 0, 0.27, 0, shell, chamfer: 0.14, in: body)
        for sx: CGFloat in [-1, 1] { for sz: CGFloat in [-1, 1] {
            box(0.42, 0.1, 0.42, sx * 1.4 * s, 0.05, sz * 1.3 * s, trim, chamfer: 0.03, in: body)
        } }
        // The A1 has two posts; the A1 mini has one arm
        for sx: CGFloat in mini ? [1] : [-1, 1] {
            box(0.36, 3.3, 0.46, sx * postX, 2.0, -0.45, shell, chamfer: 0.12, in: body)
            box(0.05, 2.7, 0.10, sx * (postX - 0.18), 2.0, -0.32, trim, chamfer: 0.01, in: body)
            box(0.37, 0.05, 0.47, sx * postX, 3.45, -0.45, accent, chamfer: 0.02, in: body)
        }
        if !mini { box(2 * postX, 0.22, 0.34, 0, 3.58, -0.45, shell, chamfer: 0.08, in: body) }
        for sx: CGFloat in [-1, 1] { rod(0.04, 3.3 * s, sx * 0.8 * s, 0.53, 0, axis: "z", steel, in: body) }
        display(1.1 * s, 0.30, 1.75 * s)
    }

    /// Bed, gantry and toolhead: the parts that move.
    private func buildMotion() {
        let bs = bedScale
        body.addChildNode(bed); body.addChildNode(gantry); gantry.addChildNode(head)

        // The node origin is the top of the build plate
        box(2.62 * bs, 0.045, 2.62 * bs, 0, -0.022, 0, plateMat, chamfer: 0.02, in: bed)
        box(2.72 * bs, 0.10, 2.72 * bs, 0, -0.10, 0, trim, chamfer: 0.03, in: bed)
        if openFrame { box(1.9 * bs, 0.08, 0.9 * bs, 0, -0.19, 0, plastic, in: bed) }
        else { for sx: CGFloat in [-1, 1] { box(0.16, 0.14, 3.2, sx * 1.1, -0.22, -0.1, plastic, in: bed) } }
        bed.addChildNode(part)

        let z: CGFloat = openFrame ? -0.30 : 0
        let len: CGFloat = openFrame ? 2 * postX : 3.3
        if openFrame {
            box(len, 0.30, 0.16, 0, 0, z, shell, chamfer: 0.05, in: gantry)
            rod(0.035, len, 0, 0.07, z + 0.10, axis: "x", steel, in: gantry)
            rod(0.035, len, 0, -0.07, z + 0.10, axis: "x", steel, in: gantry)
        } else {
            let carbon = mat(NSColor(white: 0.16, alpha: 1), metal: 0.4, rough: 0.3)
            rod(0.05, len, 0, 0.11, z, axis: "x", carbon, in: gantry)
            rod(0.05, len, 0, -0.11, z, axis: "x", carbon, in: gantry)
            for sx: CGFloat in [-1, 1] { box(0.24, 0.42, 0.34, sx * 1.58, 0, z, plastic, chamfer: 0.05, in: gantry) }
        }

        // Toolhead
        box(0.62, 0.66, 0.50, 0, 0.05, 0.06, plastic, chamfer: 0.10, in: head)
        box(0.50, 0.40, 0.03, 0, 0.10, 0.315, trim, chamfer: 0.015, in: head)
        let ring = SCNTorus(ringRadius: 0.115, pipeRadius: 0.018); ring.materials = [accent]
        let rn = SCNNode(geometry: ring); rn.position = SCNVector3(0, 0.10, 0.335); rn.eulerAngles.x = .pi / 2
        head.addChildNode(rn)
        box(0.30, 0.12, 0.26, 0, -0.32, 0.04, steel, chamfer: 0.02, in: head)
        if openFrame { box(0.36, 0.05, 0.04, 0, -0.24, 0.31, ledMat, chamfer: 0.01, in: head) }   // work light
        let cone = SCNCone(topRadius: 0.085, bottomRadius: 0.018, height: 0.14); cone.materials = [nozzleMat]
        let cn = SCNNode(geometry: cone); cn.position = SCNVector3(0, -Self.tipDrop + 0.07, 0)
        head.addChildNode(cn)

        let glow = SCNPlane(width: 0.62, height: 0.62); glow.materials = [Self.sprite(NSColor(red: 1, green: 0.42, blue: 0.10, alpha: 1), alpha: 0.8)]
        nozzleGlow.geometry = glow; nozzleGlow.position = SCNVector3(0, -Self.tipDrop + 0.03, 0.12)
        nozzleGlow.constraints = [SCNBillboardConstraint()]; nozzleGlow.renderingOrder = 15; nozzleGlow.castsShadow = false
        head.addChildNode(nozzleGlow)
    }

    // MARK: Light, ground, camera

    private func buildLights() {
        let warm = NSColor(red: 1, green: 0.93, blue: 0.80, alpha: 1)
        let l = SCNLight(); l.type = .spot; l.color = warm
        l.spotInnerAngle = 70; l.spotOuterAngle = 140
        l.attenuationStartDistance = 2; l.attenuationEndDistance = 9; l.attenuationFalloffExponent = 1
        l.castsShadow = true; l.shadowRadius = 9; l.shadowSampleCount = 24; l.shadowColor = NSColor(white: 0, alpha: 0.55)
        l.shadowMapSize = CGSize(width: 1024, height: 1024); l.zNear = 0.1; l.zFar = 12
        lamp.light = l
        if openFrame { lamp.position = SCNVector3(0.2, 0.3, 1.2); lamp.eulerAngles.x = -1.0; gantry.addChildNode(lamp) }
        else { lamp.position = SCNVector3(0, 3.95, 0.7); lamp.eulerAngles.x = -.pi / 2 - 0.12; body.addChildNode(lamp) }

        let b = SCNLight(); b.type = .omni; b.color = warm
        b.attenuationStartDistance = 1; b.attenuationEndDistance = 5; b.attenuationFalloffExponent = 1.5
        bounce.light = b; bounce.position = SCNVector3(0, openFrame ? 1.8 : 1.9, 1.3)
        body.addChildNode(bounce)

        func sun(_ i: CGFloat, _ x: CGFloat, _ y: CGFloat, _ c: NSColor) {
            let d = SCNLight(); d.type = .directional; d.intensity = i; d.color = c
            let n = SCNNode(); n.light = d; n.eulerAngles = SCNVector3(x, y, 0)
            scene.rootNode.addChildNode(n)
        }
        sun(700, -0.55, 1.05, NSColor(white: 1, alpha: 1))
        sun(520, -0.35, -2.5, NSColor(red: 0.72, green: 0.84, blue: 1, alpha: 1))     // cool rim from behind
        let a = SCNLight(); a.type = .ambient; a.intensity = 90; a.color = NSColor(red: 0.8, green: 0.87, blue: 1, alpha: 1)
        let an = SCNNode(); an.light = a; scene.rootNode.addChildNode(an)
    }

    private func buildGround() {
        let p = SCNPlane(width: 5.7, height: 5.4); p.materials = [Self.sprite(.black, alpha: 0.75)]
        let n = SCNNode(geometry: p); n.eulerAngles.x = -.pi / 2; n.position.y = -0.02
        n.renderingOrder = -2; n.castsShadow = false
        body.addChildNode(n)
    }

    private func buildCamera() {
        let c = SCNCamera()
        c.fieldOfView = 25.5; c.zNear = 1; c.zFar = 60
        c.screenSpaceAmbientOcclusionIntensity = 1.1
        c.screenSpaceAmbientOcclusionRadius = 0.35
        camera.camera = c
        camera.position = SCNVector3(4.7, 4.5, 12.4)
        camera.look(at: SCNVector3(0, openFrame ? 1.95 : 2.2, 0))
        scene.rootNode.addChildNode(camera)
    }

    // MARK: Images

    private static func sprite(_ color: NSColor, alpha: CGFloat) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .constant
        m.diffuse.contents = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in
            NSGradient(colors: [color.withAlphaComponent(alpha), color.withAlphaComponent(alpha * 0.35), color.withAlphaComponent(0)],
                       atLocations: [0, 0.45, 1], colorSpace: .sRGB)!
                .draw(fromCenter: NSPoint(x: r.midX, y: r.midY), radius: 0, toCenter: NSPoint(x: r.midX, y: r.midY), radius: r.width / 2, options: [])
            return true
        }
        m.writesToDepthBuffer = false; m.isDoubleSided = true
        return m
    }

    private static let sheen = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 20, y: 256)); p.line(to: NSPoint(x: 128, y: 256)); p.line(to: NSPoint(x: 40, y: 0)); p.line(to: NSPoint(x: -68, y: 0)); p.close()
        NSGradient(starting: NSColor(white: 1, alpha: 0.02), ending: NSColor(white: 1, alpha: 0.07))!.draw(in: p, angle: 90)
        let q = NSBezierPath()
        q.move(to: NSPoint(x: 146, y: 256)); q.line(to: NSPoint(x: 164, y: 256)); q.line(to: NSPoint(x: 76, y: 0)); q.line(to: NSPoint(x: 58, y: 0)); q.close()
        NSGradient(starting: NSColor(white: 1, alpha: 0.01), ending: NSColor(white: 1, alpha: 0.05))!.draw(in: q, angle: 90)
        return true
    }

    /// Studio environment (equirect): overhead softbox and two strip lights over a dark floor, for the shell to reflect.
    private static let studio = NSImage(size: NSSize(width: 1024, height: 512), flipped: false) { r in
        NSGradient(colors: [NSColor(white: 0.42, alpha: 1), NSColor(white: 0.17, alpha: 1), NSColor(white: 0.05, alpha: 1)],
                   atLocations: [0, 0.5, 1], colorSpace: .deviceGray)!.draw(in: r, angle: -90)
        func soft(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ white: CGFloat) {
            NSColor(white: white, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 24, yRadius: 24).fill()
        }
        soft(260, 372, 420, 90, 0.95); soft(720, 210, 70, 200, 0.9); soft(130, 230, 46, 170, 0.8)
        return true
    }
}
