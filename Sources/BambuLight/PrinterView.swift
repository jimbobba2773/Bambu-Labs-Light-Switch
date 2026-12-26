import SwiftUI

/// Simple front-on drawing of the printer, for people who prefer it to the 3D scene.
struct PrinterFlatView: View {
    @EnvironmentObject var p: Printer

    private var lit: Bool { p.lightOn && p.connected }
    private var progress: Double {
        p.phase == .finished ? 1 : p.phase.isActive ? Double(p.progress ?? 0) / 100 : 0
    }
    private var filament: Color {
        p.filament.rgb.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? Color(red: 0.10, green: 0.72, blue: 0.62)
    }

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            drawing(side)
                .frame(width: side, height: side)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .animation(.easeInOut(duration: 0.35), value: lit)
        .animation(.easeInOut(duration: 0.6), value: progress)
    }

    private func drawing(_ s: CGFloat) -> some View {
        let open = p.model.isOpenFrame
        let inset = s * 0.075, inner = s - inset * 2, floor = s * 0.80
        let shell = LinearGradient(colors: [Color(white: 0.24), Color(white: 0.11)], startPoint: .top, endPoint: .bottom)
        let metal = Color(white: lit ? 0.62 : 0.40)
        let partHeight = s * 0.30 * progress
        let bedY = open ? floor - s * 0.06 : s * 0.42 + partHeight
        let headY = open ? bedY - partHeight - s * 0.115 : s * 0.42 - s * 0.115

        return ZStack {
            if open {
                RoundedRectangle(cornerRadius: s * 0.05, style: .continuous).fill(shell)
                    .frame(width: s, height: s * 0.15).position(x: s / 2, y: s * 0.90)
                ForEach(p.model == .a1mini ? [s * 0.92] : [s * 0.08, s * 0.92], id: \.self) { x in
                    RoundedRectangle(cornerRadius: s * 0.02, style: .continuous).fill(shell)
                        .frame(width: s * 0.075, height: s * 0.82).position(x: x, y: s * 0.43)
                }
                if p.model != .a1mini {
                    RoundedRectangle(cornerRadius: s * 0.02, style: .continuous).fill(shell)
                        .frame(width: s * 0.92, height: s * 0.06).position(x: s / 2, y: s * 0.05)
                }
            } else {
                RoundedRectangle(cornerRadius: s * 0.07, style: .continuous).fill(shell)
                RoundedRectangle(cornerRadius: s * 0.035, style: .continuous)
                    .fill(LinearGradient(colors: lit ? [Color(red: 1, green: 0.95, blue: 0.82), Color(red: 0.96, green: 0.84, blue: 0.62)]
                                                     : [Color(white: 0.17), Color(white: 0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: inner, height: floor - inset * 0.2).position(x: s / 2, y: inset + (floor - inset * 0.2) / 2)
                Capsule().fill(lit ? .white : Color(white: 0.28))
                    .frame(width: inner * 0.86, height: s * 0.012).position(x: s / 2, y: inset + s * 0.022)
                    .shadow(color: lit ? .white : .clear, radius: 5)
            }

            // Gantry, toolhead and nozzle
            Rectangle().fill(metal).frame(width: open ? s * 0.84 : inner, height: s * 0.022).position(x: s / 2, y: headY)
            RoundedRectangle(cornerRadius: s * 0.025, style: .continuous).fill(Color(white: 0.16))
                .overlay(Circle().strokeBorder(Color.brand, lineWidth: 2).padding(s * 0.035))
                .frame(width: s * 0.14, height: s * 0.13).position(x: s / 2, y: headY)
            Triangle().fill((p.nozzle ?? 0) > 50 ? Color.heat : metal)
                .frame(width: s * 0.045, height: s * 0.04).position(x: s / 2, y: headY + s * 0.09)

            // The print and the plate it sits on
            RoundedRectangle(cornerRadius: s * 0.015, style: .continuous).fill(filament.gradient)
                .frame(width: s * 0.24, height: partHeight).position(x: s / 2, y: bedY - partHeight / 2)
            RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.72, green: 0.56, blue: 0.32))
                .frame(width: s * 0.66, height: s * 0.022).position(x: s / 2, y: bedY + s * 0.011)
            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.20))
                .frame(width: s * 0.70, height: s * 0.022).position(x: s / 2, y: bedY + s * 0.033)

            Text(p.model.name).font(.system(size: s * 0.055, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75)).position(x: s / 2, y: s * 0.905)
        }
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
