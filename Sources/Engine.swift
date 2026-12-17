import SwiftUI

struct Spark {
    var p: CGPoint
    var v: CGPoint
    var life: Double
    var r: CGFloat
}

/// Little glowing particles that fly out of things.
final class SparkField {
    var items: [Spark] = []

    func burst(at p: CGPoint, count: Int, speed: CGFloat) {
        for _ in 0..<count {
            let a = Double.random(in: 0..<(2 * Double.pi))
            let s = CGFloat.random(in: 0...max(0.01, speed))
            items.append(Spark(p: p, v: CGPoint(x: CGFloat(cos(a)) * s, y: CGFloat(sin(a)) * s),
                               life: 1, r: CGFloat.random(in: 1...3.5)))
        }
        if items.count > 350 { items.removeFirst(items.count - 350) }
    }

    func step(_ dt: Double) {
        let k = CGFloat(dt * 60)
        let damp = CGFloat(pow(0.08, dt))
        for i in items.indices {
            items[i].p = items[i].p + items[i].v * k
            items[i].v = items[i].v * damp
            items[i].life -= dt * 1.5
        }
        items.removeAll { $0.life <= 0 }
    }

    func draw(_ ctx: GraphicsContext, color: Color) {
        for s in items {
            var c = ctx
            c.opacity = max(0, s.life)
            c.fill(circlePath(s.p, s.r * CGFloat(s.life) + 0.3), with: .color(color))
        }
    }
}

/// Base class for every toy: physics in update(), drawing in draw(), touches in began/moved/ended.
/// All points are relative to the centre of the round screen.
class ToySim: ObservableObject {
    let color: Color
    var R: CGFloat = 150
    var down = false
    var finger: CGPoint = .zero
    var time: Double = 0
    var flash: Double = 0.45
    let sparks = SparkField()
    private var lastDate: Double = 0
    private var dust: [(x: CGFloat, y: CGFloat, s: CGFloat, r: CGFloat)] = (0..<28).map { _ in
        (CGFloat.random(in: -1...1), CGFloat.random(in: -1...1), CGFloat.random(in: 0.02...0.08), CGFloat.random(in: 0.5...1.8))
    }

    init(color: Color) { self.color = color }

    var glow: GraphicsContext.Filter { .shadow(color: color, radius: 10) }

    func update(_ dt: Double) {}
    func draw(_ ctx: inout GraphicsContext) {}
    func began(_ p: CGPoint) {}
    func moved(_ p: CGPoint) {}
    func ended() {}

    func frame(date: Date, size: CGSize) {
        let now = date.timeIntervalSinceReferenceDate
        let dt = lastDate == 0 ? 1.0 / 60 : min(1.0 / 20, max(0, now - lastDate))
        lastDate = now
        time += dt
        R = min(size.width, size.height) / 2
        for i in dust.indices {
            dust[i].y -= dust[i].s * CGFloat(dt)
            if dust[i].y < -1 { dust[i].y = 1 }
        }
        update(dt)
        sparks.step(dt)
        flash = max(0, flash - dt * 2.5)
    }

    func render(_ context: inout GraphicsContext, size: CGSize) {
        var ctx = context
        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        let full = Path(CGRect(x: -R, y: -R, width: R * 2, height: R * 2))
        ctx.fill(full, with: .radialGradient(Gradient(colors: [color.opacity(0.22), .black]),
                                             center: .zero, startRadius: 0, endRadius: R))
        for d in dust {
            var c = ctx
            c.opacity = 0.25 + 0.2 * sin(time * 2 + Double(d.x) * 9)
            c.fill(circlePath(CGPoint(x: d.x * R, y: d.y * R), d.r), with: .color(color))
        }
        draw(&ctx)
        sparks.draw(ctx, color: color)
        if flash > 0 {
            var c = ctx
            c.opacity = flash * 0.5
            c.fill(full, with: .color(.white))
        }
        ctx.fill(full, with: .radialGradient(Gradient(stops: [
            .init(color: .clear, location: 0.72),
            .init(color: Color.black.opacity(0.85), location: 1)
        ]), center: .zero, startRadius: 0, endRadius: R))
    }
}

/// Runs a ToySim at the screen's refresh rate and feeds it touches.
struct ToyCanvas: View {
    @StateObject private var sim: ToySim

    init(make: @escaping () -> ToySim) {
        _sim = StateObject(wrappedValue: make())
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation) { timeline in
                Canvas { ctx, size in
                    sim.frame(date: timeline.date, size: size)
                    sim.render(&ctx, size: size)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let p = CGPoint(x: v.location.x - geo.size.width / 2, y: v.location.y - geo.size.height / 2)
                        sim.finger = p
                        if !sim.down {
                            sim.down = true
                            sim.began(p)
                        } else {
                            sim.moved(p)
                        }
                    }
                    .onEnded { _ in
                        sim.down = false
                        sim.ended()
                    }
            )
        }
    }
}
