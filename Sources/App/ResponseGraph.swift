import SwiftUI

/// The correction being applied, on a real log-frequency / dB grid.
struct ResponseGraph: View {
    let profile: Profile?
    let live: Bool

    var body: some View {
        let values = profile.map { EQ.response($0, at: EQ.graphFrequencies) } ?? []
        let peak = values.map { abs($0) }.max() ?? 0
        let range: Double = peak > 11.5 ? 18 : 12
        let ink = live ? Theme.signal : Theme.dim

        Canvas { ctx, size in
            let plot = CGRect(x: 24, y: 5, width: size.width - 26, height: size.height - 19)
            func x(_ f: Double) -> CGFloat { plot.minX + CGFloat(log10(f / 20) / 3) * plot.width }
            func y(_ db: Double) -> CGFloat { plot.midY - CGFloat(db / range) * plot.height / 2 }

            // Vertical grid: decades heavier than in-between marks.
            for f in [50.0, 200, 500, 2000, 5000] {
                var p = Path()
                p.move(to: CGPoint(x: x(f), y: plot.minY))
                p.addLine(to: CGPoint(x: x(f), y: plot.maxY))
                ctx.stroke(p, with: .color(Theme.line.opacity(0.6)), lineWidth: 0.5)
            }
            for f in [100.0, 1000, 10000] {
                var p = Path()
                p.move(to: CGPoint(x: x(f), y: plot.minY))
                p.addLine(to: CGPoint(x: x(f), y: plot.maxY))
                ctx.stroke(p, with: .color(Theme.line), lineWidth: 1)
            }

            // Horizontal grid.
            for db in stride(from: -range, through: range, by: range / 2) {
                var p = Path()
                p.move(to: CGPoint(x: plot.minX, y: y(db)))
                p.addLine(to: CGPoint(x: plot.maxX, y: y(db)))
                ctx.stroke(p, with: .color(db == 0 ? Theme.faint : Theme.line),
                           lineWidth: db == 0 ? 1 : 0.5)
                let label = db == 0 ? "0" : String(format: "%+.0f", db).replacingOccurrences(of: "-", with: "−")
                ctx.draw(Text(label).font(Theme.mono(8)).foregroundColor(Theme.faint),
                         at: CGPoint(x: plot.minX - 4, y: y(db)), anchor: .trailing)
            }

            // Frequency labels.
            let labels: [(Double, String, UnitPoint)] = [
                (20, "20", .topLeading), (100, "100", .top), (1000, "1k", .top),
                (10000, "10k", .top), (20000, "20k", .topTrailing),
            ]
            for (f, s, anchor) in labels {
                ctx.draw(Text(s).font(Theme.mono(8)).foregroundColor(Theme.faint),
                         at: CGPoint(x: x(f), y: plot.maxY + 4), anchor: anchor)
            }

            guard !values.isEmpty else {
                var flat = Path()
                flat.move(to: CGPoint(x: plot.minX, y: y(0)))
                flat.addLine(to: CGPoint(x: plot.maxX, y: y(0)))
                ctx.stroke(flat, with: .color(Theme.dim),
                           style: StrokeStyle(lineWidth: 1.2, dash: [2, 3]))
                return
            }

            var curve = Path()
            for (i, f) in EQ.graphFrequencies.enumerated() {
                let pt = CGPoint(x: x(f), y: y(max(-range, min(range, values[i]))))
                if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            var area = curve
            area.addLine(to: CGPoint(x: plot.maxX, y: y(0)))
            area.addLine(to: CGPoint(x: plot.minX, y: y(0)))
            area.closeSubpath()
            ctx.fill(area, with: .color(ink.opacity(0.09)))
            ctx.stroke(curve, with: .color(ink),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .animation(.easeOut(duration: 0.18), value: live)
    }
}
