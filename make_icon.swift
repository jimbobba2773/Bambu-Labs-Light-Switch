// Generates Resources/AppIcon.icns from the app's own 3D printer. Run from the project folder:
//   swiftc -parse-as-library make_icon.swift Sources/BambuLight/{PrinterRig,PrintShape,PrintModel,Model}.swift -o /tmp/make_icon && /tmp/make_icon
import AppKit
import SceneKit

@main
struct MakeIcon {
    static func main() throws {
        let rig = PrinterRig(model: .p1s)
        rig.update(.init(lightOn: true, nozzleHeat: 0, bedHeat: 0, progress: 0.94, filament: [0.98, 0.36, 0.10]), animated: false)
        rig.camera.position = SCNVector3(3.1, 3.7, 12.6)
        rig.camera.look(at: SCNVector3(0.12, 2.0, 0))
        rig.camera.camera?.fieldOfView = 23
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = rig.scene; renderer.pointOfView = rig.camera
        _ = renderer.snapshot(atTime: 0, with: CGSize(width: 64, height: 64), antialiasingMode: .none)
        let printer = renderer.snapshot(atTime: 1, with: CGSize(width: 1024, height: 1024), antialiasingMode: .multisampling4X)

        let fm = FileManager.default, set = "Resources/AppIcon.iconset"
        try? fm.removeItem(atPath: set)
        try fm.createDirectory(atPath: set, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            try png(printer, base).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base).png"))
            try png(printer, base * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)@2x.png"))
        }
        let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        t.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
        try t.run(); t.waitUntilExit()
        try? fm.removeItem(atPath: set)
    }

    static func png(_ printer: NSImage, _ px: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!; NSGraphicsContext.current = ctx; ctx.imageInterpolation = .high
        let u = CGFloat(px) / 1024
        ctx.cgContext.scaleBy(x: u, y: u)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
        tile.addClip()
        NSGradient(starting: NSColor(srgbRed: 1, green: 0.84, blue: 0.47, alpha: 1), ending: NSColor(srgbRed: 0.96, green: 0.56, blue: 0.16, alpha: 1))!.draw(in: tile, angle: -90)
        NSGradient(starting: NSColor(white: 1, alpha: 0.55), ending: NSColor(white: 1, alpha: 0))!
            .draw(fromCenter: NSPoint(x: 480, y: 540), radius: 0, toCenter: NSPoint(x: 480, y: 540), radius: 460, options: [])
        printer.draw(in: NSRect(x: 206, y: 196, width: 650, height: 650))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
}
