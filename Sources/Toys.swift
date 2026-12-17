import SwiftUI

extension ToySim {
    func label(_ ctx: GraphicsContext, _ s: String, size: CGFloat, at p: CGPoint, opacity: Double = 0.85, color c: Color = .white) {
        ctx.draw(Text(s).font(.system(size: size, weight: .semibold, design: .rounded))
                    .foregroundColor(c.opacity(opacity)), at: p)
    }
}

// MARK: - 1. Spin dial

final class SpinSim: ToySim {
    var angle = 0.0, vel = 0.0, lastA = 0.0
    var lastTick = 0, lastTickTime = 0.0
    var best = UserDefaults.standard.integer(forKey: "spinBest")

    var dot: CGPoint { CGPoint(x: CGFloat(cos(angle)) * R * 0.6, y: CGFloat(sin(angle)) * R * 0.6) }
    var rpm: Int { Int(abs(vel) / (2 * Double.pi) * 60) }

    override func began(_ p: CGPoint) {
        lastA = atan2(Double(p.y), Double(p.x))
        vel *= 0.3
        Haptics.shared.tap()
    }
    override func moved(_ p: CGPoint) {
        let a = atan2(Double(p.y), Double(p.x))
        var d = a - lastA
        if d > Double.pi { d -= 2 * Double.pi }
        if d < -Double.pi { d += 2 * Double.pi }
        angle += d
        vel = vel * 0.5 + d * 60 * 0.5
        lastA = a
    }
    override func update(_ dt: Double) {
        if !down {
            angle += vel * dt
            vel *= pow(0.55, dt)
            if abs(vel) < 0.02 { vel = 0 }
        }
        let tk = Int(floor(angle * 4))
        if tk != lastTick && time - lastTickTime > 0.025 {
            lastTick = tk
            lastTickTime = time
            Haptics.shared.tick(0.3 + abs(vel) / 30)
            Synth.shared.tone(1300, 0.025, .square, 0.04)
        }
        if abs(vel) > 5 { sparks.burst(at: dot, count: 1, speed: R * 0.015) }
        if rpm > best {
            best = rpm
            UserDefaults.standard.set(best, forKey: "spinBest")
        }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)
        g.stroke(circlePath(.zero, R * 0.82), with: .color(color),
                 style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [R * 0.16, R * 0.1], dashPhase: -CGFloat(angle) * R * 0.82))
        let spread = min(1.0, abs(vel) / 12) * 0.07
        if spread > 0.005 {
            for k in 1...14 {
                let a = angle - (vel > 0 ? 1 : -1) * Double(k) * spread
                var c = ctx
                c.opacity = 0.5 * (1 - Double(k) / 14)
                c.fill(circlePath(CGPoint(x: CGFloat(cos(a)) * R * 0.6, y: CGFloat(sin(a)) * R * 0.6), R * 0.07), with: .color(color))
            }
        }
        g.fill(circlePath(dot, R * 0.09), with: .color(.white))
        label(ctx, "\(rpm)", size: R * 0.2, at: CGPoint(x: 0, y: -R * 0.04))
        label(ctx, "RPM · best \(best)", size: R * 0.075, at: CGPoint(x: 0, y: R * 0.13), opacity: 0.6, color: color)
    }
}

// MARK: - 2. Zipper

final class ZipperSim: ToySim {
    var z: CGFloat = 0
    var lastTooth = 0
    var opened = false
    let teeth = 18

    override func began(_ p: CGPoint) { Haptics.shared.tap(); moved(p) }
    override func moved(_ p: CGPoint) { z = clamp((p.y + R * 0.6) / (R * 1.2), 0, 1) }
    override func update(_ dt: Double) {
        if !down {
            z *= CGFloat(pow(0.12, dt))
            if z < 0.002 { z = 0 }
        }
        let tooth = Int(z * CGFloat(teeth))
        if tooth != lastTooth {
            lastTooth = tooth
            Haptics.shared.select()
            Synth.shared.tone(Double.random(in: 1700...2400), 0.015, .saw, 0.035)
            sparks.burst(at: CGPoint(x: 0, y: -R * 0.6 + z * R * 1.2 + R * 0.07), count: 3, speed: R * 0.02)
        }
        if z > 0.97 && !opened {
            opened = true
            flash = 0.4
            Haptics.shared.success()
            Synth.shared.tone(600, 0.25, .triangle, 0.12, to: 1200)
        }
        if z < 0.5 { opened = false }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)
        let top = -R * 0.6, len = R * 1.2, y = top + z * len, w = R * 0.22
        for i in 0..<teeth {
            let yy = top + CGFloat(i) * len / CGFloat(teeth)
            let o: CGFloat = yy < y ? (y - yy) / len * w * 1.6 : 0
            var p = Path()
            p.move(to: CGPoint(x: -w / 2 - o, y: yy)); p.addLine(to: CGPoint(x: -4 - o, y: yy))
            p.move(to: CGPoint(x: 4 + o, y: yy)); p.addLine(to: CGPoint(x: w / 2 + o, y: yy))
            g.stroke(p, with: .color(color), lineWidth: 2.5)
        }
        g.fill(Path(roundedRect: CGRect(x: -R * 0.08, y: y, width: R * 0.16, height: R * 0.15), cornerRadius: 4), with: .color(.white))
        var ring = ctx
        ring.opacity = 0.5
        ring.stroke(circlePath(.zero, R * 0.9), with: .color(color), lineWidth: 2)
    }
}

// MARK: - 3. Glow ball

final class BallSim: ToySim {
    var pos: CGPoint = .zero
    var vel: CGPoint = .zero
    var ripples: [(p: CGPoint, r: CGFloat)] = []
    var wallCooldown = 0.0

    override func began(_ p: CGPoint) {
        ripples.append((p: p, r: 10))
        sparks.burst(at: p, count: 14, speed: R * 0.03)
        Haptics.shared.softTap()
        Synth.shared.tone(260, 0.3, .sine, 0.22, to: 620)
    }
    override func update(_ dt: Double) {
        let target = down ? finger : .zero
        let k = CGFloat(dt * 60)
        vel = (vel + (target - pos) * (0.08 * k)) * CGFloat(pow(0.82, dt * 60))
        pos = pos + vel * k
        let maxR = R * 0.7
        let d = pos.length
        wallCooldown -= dt
        if d > maxR {
            pos = pos * (maxR / d)
            if vel.length > R * 0.03 && wallCooldown <= 0 {
                wallCooldown = 0.15
                Haptics.shared.tick(Double(vel.length / (R * 0.08)))
                Synth.shared.tone(180, 0.08, .sine, 0.2)
            }
        }
        if vel.length > R * 0.008 { sparks.burst(at: pos, count: 1, speed: R * 0.004) }
        for i in ripples.indices { ripples[i].r += CGFloat(dt) * R * 1.2 }
        ripples.removeAll { $0.r > R }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)
        g.stroke(circlePath(.zero, R * 0.85), with: .color(color), lineWidth: 2)
        var faint = g
        faint.opacity = 0.4
        faint.stroke(circlePath(.zero, R * 0.6), with: .color(color), lineWidth: 2)
        for rp in ripples {
            var c = g
            c.opacity = Double(max(0, 1 - rp.r / R))
            c.stroke(circlePath(rp.p, rp.r), with: .color(color), lineWidth: 2)
        }
        let sx = R * 0.16 + abs(vel.x) * 0.4, sy = R * 0.16 + abs(vel.y) * 0.4
        g.fill(Path(ellipseIn: CGRect(x: pos.x - sx, y: pos.y - sy, width: sx * 2, height: sy * 2)), with: .color(.white))
    }
}

// MARK: - 4. Shatter

struct Shard {
    var p: CGPoint
    var v: CGPoint
    var rot: Double
    var vr: Double
    var pts: [CGPoint]
    var life: Double
}

final class ShatterSim: ToySim {
    var shards: [Shard] = []
    var cracks = UserDefaults.standard.integer(forKey: "cracks")

    override func began(_ p: CGPoint) {
        let u = R / 150
        for _ in 0..<12 {
            let a = Double.random(in: 0..<(2 * Double.pi))
            let s = CGFloat.random(in: 1...4) * u
            let size = CGFloat.random(in: 4...18) * u
            let pts: [CGPoint] = (0..<6).map { k in
                let b = Double(k) / 6 * 2 * Double.pi
                let q = size * CGFloat.random(in: 0.6...1.2)
                return CGPoint(x: CGFloat(cos(b)) * q, y: CGFloat(sin(b)) * q)
            }
            shards.append(Shard(p: p, v: CGPoint(x: CGFloat(cos(a)) * s, y: CGFloat(sin(a)) * s),
                                rot: 0, vr: Double.random(in: -0.2...0.2), pts: pts, life: 1))
        }
        cracks += 1
        UserDefaults.standard.set(cracks, forKey: "cracks")
        flash = 0.6
        Haptics.shared.thud()
        Synth.shared.noise()
        for d in [0.0, 0.06, 0.13] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                Synth.shared.tone(Double.random(in: 2500...5000), 0.12, .sine, 0.06)
                Haptics.shared.tick(0.4)
            }
        }
    }
    override func update(_ dt: Double) {
        let k = CGFloat(dt * 60)
        let u = R / 150
        for i in shards.indices {
            shards[i].p = shards[i].p + shards[i].v * k
            shards[i].v.y += 0.08 * k * u
            shards[i].rot += shards[i].vr * Double(k)
            shards[i].life -= dt * 0.5
        }
        shards.removeAll { $0.life <= 0 || $0.p.y > R * 1.3 }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        if shards.isEmpty {
            var c = ctx
            c.opacity = 0.16
            c.fill(circlePath(.zero, R), with: .color(color))
            label(ctx, "tap to crack", size: R * 0.1, at: .zero)
        }
        var g = ctx
        g.addFilter(glow)
        for s in shards {
            var c = g
            c.translateBy(x: s.p.x, y: s.p.y)
            c.rotate(by: .radians(s.rot))
            c.opacity = max(0, s.life)
            var path = Path()
            path.addLines(s.pts)
            path.closeSubpath()
            c.fill(path, with: .color(color))
        }
        label(ctx, "\(cracks) cracked", size: R * 0.07, at: CGPoint(x: 0, y: R * 0.72), opacity: 0.55, color: color)
    }
}

// MARK: - 6. Bubble wrap

final class BubbleSim: ToySim {
    struct Bubble { var p: CGPoint; var popped = false }
    var bubbles: [Bubble] = []
    var builtFor: CGFloat = 0
    var r: CGFloat = 10
    var refillAt: Double? = nil

    func build() {
        bubbles = []
        r = R * 0.11
        let step = r * 2.25
        var row = 0
        var y = -R * 0.8
        while y <= R * 0.8 {
            var x = -R * 0.85 + (row % 2 == 0 ? 0 : step / 2)
            while x <= R * 0.85 {
                let p = CGPoint(x: x, y: y)
                if p.length + r < R * 0.86 { bubbles.append(Bubble(p: p)) }
                x += step
            }
            y += step * 0.87
            row += 1
        }
        builtFor = R
    }
    func tryPop(_ p: CGPoint) {
        for i in bubbles.indices where !bubbles[i].popped && (bubbles[i].p - p).length < r {
            bubbles[i].popped = true
            Haptics.shared.pop()
            Synth.shared.noise(0.06, 0.35)
            Synth.shared.tone(900, 0.06, .sine, 0.15, to: 200)
            sparks.burst(at: bubbles[i].p, count: 8, speed: R * 0.02)
            if bubbles.allSatisfy({ $0.popped }) && refillAt == nil {
                Haptics.shared.success()
                refillAt = time + 1.2
            }
        }
    }
    override func began(_ p: CGPoint) { tryPop(p) }
    override func moved(_ p: CGPoint) { tryPop(p) }
    override func update(_ dt: Double) {
        if builtFor != R { build() }
        if let t = refillAt, time >= t {
            refillAt = nil
            for i in bubbles.indices { bubbles[i].popped = false }
            flash = 0.3
            Haptics.shared.tick(0.5)
            Synth.shared.tone(400, 0.25, .sine, 0.12, to: 800)
        }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(.shadow(color: color, radius: 6))
        for b in bubbles {
            if b.popped {
                var c = ctx
                c.opacity = 0.35
                c.stroke(circlePath(b.p, r * 0.75), with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            } else {
                g.fill(circlePath(b.p, r), with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(0.9), color.opacity(0.7), color.opacity(0.25)]),
                    center: CGPoint(x: b.p.x - r * 0.35, y: b.p.y - r * 0.35), startRadius: 0, endRadius: r * 1.4))
            }
        }
    }
}
