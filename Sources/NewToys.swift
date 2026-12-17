import SwiftUI

func starPath(center c: CGPoint, outer: CGFloat, inner: CGFloat) -> Path {
    var path = Path()
    for i in 0..<10 {
        let r = i % 2 == 0 ? outer : inner
        let a = -Double.pi / 2 + Double(i) * Double.pi / 5
        let pt = CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)
        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
    }
    path.closeSubpath()
    return path
}

// MARK: - Buddy with star eyes

final class BuddySim: ToySim {
    var eye: CGPoint = .zero
    var blink = 0.0
    var joy = 0.0
    var purr = 0.0
    var wow = 0.0                 // 1 = star eyes

    override func began(_ p: CGPoint) {
        blink = 1
        sparks.burst(at: p, count: 10, speed: R * 0.025)
        Haptics.shared.softTap()
        Synth.shared.tone(500, 0.15, .triangle, 0.15, to: 900)
    }
    override func update(_ dt: Double) {
        let target = down ? finger * 0.07 : CGPoint(x: CGFloat(sin(time)) * R * 0.03, y: 0)
        eye = eye + (target - eye) * CGFloat(min(1, dt * 9))
        if blink > 0 { blink -= dt * 5 } else if Double.random(in: 0...1) < dt * 0.25 { blink = 1 }
        if down {
            joy = min(1, joy + dt * 0.3)
            purr += dt
            if purr > 0.12 {
                purr = 0
                Haptics.shared.tick(0.2 + joy * 0.4)
            }
        } else {
            joy = max(0, joy - dt * 0.1)
        }
        let wasWow = wow
        wow = joy > 0.65 ? min(1, wow + dt * 4) : max(0, wow - dt * 3)
        if wasWow < 1 && wow >= 1 {
            Haptics.shared.success()
            Synth.shared.tone(880, 0.25, .triangle, 0.13, to: 1760)
            sparks.burst(at: .zero, count: 30, speed: R * 0.04)
        }
        if wow > 0.9 && Double.random(in: 0...1) < dt * 5 {
            sparks.burst(at: CGPoint(x: CGFloat.random(in: -R * 0.7...R * 0.7), y: CGFloat.random(in: -R * 0.7...R * 0.2)), count: 2, speed: R * 0.008)
        }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)
        let h = CGFloat(max(0.1, abs(1 - blink * 2)))
        let ew = R * 0.17, eh = R * 0.3 * h
        for s in [-1.0, 1.0] {
            let cx = CGFloat(s) * R * 0.3, cy = -R * 0.12
            g.fill(Path(roundedRect: CGRect(x: cx - ew, y: cy - eh, width: ew * 2, height: eh * 2), cornerRadius: ew), with: .color(color.opacity(0.95)))
            let pc = CGPoint(x: cx + eye.x, y: cy + eye.y * h + (h < 1 ? 0 : R * 0.02))
            if h > 0.35 {
                if wow > 0.5 {
                    ctx.fill(starPath(center: CGPoint(x: cx, y: cy), outer: R * 0.14 * CGFloat(wow), inner: R * 0.06 * CGFloat(wow)), with: .color(.black))
                } else {
                    ctx.fill(circlePath(pc, R * 0.085), with: .color(.black))
                    ctx.fill(circlePath(pc + CGPoint(x: R * 0.025, y: -R * 0.03), R * 0.025), with: .color(.white))
                }
            }
            if joy > 0.2 {
                var cheek = ctx
                cheek.opacity = joy * 0.5
                cheek.fill(Path(ellipseIn: CGRect(x: cx + CGFloat(s) * R * 0.08 - R * 0.09, y: R * 0.2, width: R * 0.18, height: R * 0.08)), with: .color(.pink))
            }
        }
        // mouth: a thin smile that opens up into a happy half-moon
        let mw = R * (0.17 + 0.08 * CGFloat(joy)), my = R * 0.3
        var mouth = Path()
        if joy < 0.45 {
            mouth.move(to: CGPoint(x: -mw, y: my))
            mouth.addQuadCurve(to: CGPoint(x: mw, y: my), control: CGPoint(x: 0, y: my + R * (0.06 + 0.1 * CGFloat(joy))))
            g.stroke(mouth, with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        } else {
            let depth = R * (0.1 + 0.12 * CGFloat(joy))
            mouth.move(to: CGPoint(x: -mw, y: my))
            mouth.addQuadCurve(to: CGPoint(x: mw, y: my), control: CGPoint(x: 0, y: my + depth * 2))
            mouth.closeSubpath()
            g.fill(mouth, with: .color(color.opacity(0.95)))
        }
        if wow > 0.5 {
            for (i, o) in [CGPoint(x: -0.78, y: -0.42), CGPoint(x: 0.8, y: -0.5), CGPoint(x: 0.7, y: 0.45)].enumerated() {
                var sp = ctx
                sp.opacity = 0.5 + 0.5 * sin(time * 5 + Double(i))
                let c = CGPoint(x: o.x * R, y: o.y * R)
                var plus = Path()
                plus.move(to: CGPoint(x: c.x - 6, y: c.y)); plus.addLine(to: CGPoint(x: c.x + 6, y: c.y))
                plus.move(to: CGPoint(x: c.x, y: c.y - 6)); plus.addLine(to: CGPoint(x: c.x, y: c.y + 6))
                sp.stroke(plus, with: .color(.yellow), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        if !down && joy < 0.05 {
            label(ctx, "hold to pet", size: R * 0.07, at: CGPoint(x: 0, y: R * 0.68), opacity: 0.45, color: color)
        }
    }
}

// MARK: - Gravity ball (tilt or drag)

final class GravityBallSim: ToySim {
    var p: CGPoint = .zero          // in units of the screen radius
    var v: CGPoint = .zero
    var trail: [CGPoint] = []
    var hitCooldown = 0.0
    let rad: CGFloat = 0.17

    override init(color: Color) {
        super.init(color: color)
        Motion.shared.start()
    }
    deinit { Motion.shared.stop() }

    override func began(_ p: CGPoint) {
        Haptics.shared.softTap()
        Synth.shared.tone(300, 0.12, .sine, 0.15, to: 520)
    }
    override func update(_ dt: Double) {
        hitCooldown -= dt
        let h = CGFloat(dt)
        if down {
            // hold the ball with your finger
            let target = finger * (1 / max(R, 1))
            v = (target - p) * 14
        } else if let g = Motion.shared.gravity {
            v = v + g * (3.2 * h)
            v = v * CGFloat(pow(0.7, dt))
        } else {
            v = v * CGFloat(pow(0.35, dt))
        }
        p = p + v * h
        let maxR = 0.86 - rad
        let d = p.length
        if d > maxR {
            let n = p * (1 / d)
            p = n * maxR
            let vn = v.x * n.x + v.y * n.y
            if vn > 0 {
                v = v - n * (vn * 1.6)
                if vn > 0.25 && hitCooldown <= 0 {
                    hitCooldown = 0.08
                    Haptics.shared.tick(Double(min(1, vn / 1.5)))
                    Synth.shared.tone(150 + Double(vn) * 60, 0.07, .sine, Float(min(0.25, vn * 0.2)))
                    sparks.burst(at: p * R, count: 4, speed: R * 0.02)
                }
            }
        }
        trail.append(p)
        if trail.count > 14 { trail.removeFirst() }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)
        for (i, t) in trail.enumerated() {
            var c = ctx
            c.opacity = 0.35 * Double(i) / Double(max(1, trail.count))
            c.fill(circlePath(t * R, rad * R * (0.5 + 0.5 * CGFloat(i) / CGFloat(max(1, trail.count)))), with: .color(color))
        }
        let sq = 1 + min(0.18, v.length * 0.05)
        let rect = CGRect(x: p.x * R - rad * R * sq, y: p.y * R - rad * R / sq, width: rad * R * 2 * sq, height: rad * R * 2 / sq)
        g.fill(Path(ellipseIn: rect), with: .radialGradient(
            Gradient(colors: [.white, color.opacity(0.85)]),
            center: CGPoint(x: p.x * R - rad * R * 0.3, y: p.y * R - rad * R * 0.3), startRadius: 0, endRadius: rad * R * 1.4))
        var ring = ctx
        ring.opacity = 0.35
        ring.stroke(circlePath(.zero, R * 0.86), with: .color(color), lineWidth: 2)
    }
}

// MARK: - Newton's cradle

final class CradleSim: ToySim {
    let n = 5
    var th = [Double](repeating: 0, count: 5)
    var w = [Double](repeating: 0, count: 5)
    var grabbed: ClosedRange<Int>? = nil
    var lastTh = 0.0
    var hitCooldown = 0.0

    private var r: CGFloat { R * 0.11 }
    private var L: CGFloat { R * 0.62 }
    private var pivotY: CGFloat { -R * 0.5 }
    private func pivotX(_ i: Int) -> CGFloat { CGFloat(i - 2) * r * 2 }
    private func pos(_ i: Int) -> CGPoint {
        CGPoint(x: pivotX(i) + L * CGFloat(sin(th[i])), y: pivotY + L * CGFloat(cos(th[i])))
    }

    override func began(_ p: CGPoint) {
        // grab the end ball on the side you touched (plus any balls between it and your finger)
        let left = p.x < 0
        var idx = 0
        var best = CGFloat.greatestFiniteMagnitude
        for i in 0..<n {
            let d = (pos(i) - p).length
            if d < best { best = d; idx = i }
        }
        if left { idx = min(idx, 2) } else { idx = max(idx, 2) }
        grabbed = left ? 0...idx : idx...(n - 1)
        for i in grabbed! { w[i] = 0 }
        lastTh = th[grabbed!.lowerBound]
        Haptics.shared.tap()
    }
    override func moved(_ p: CGPoint) {
        guard let g = grabbed else { return }
        let left = g.lowerBound == 0
        let ref = left ? g.upperBound : g.lowerBound
        var a = Double(atan2(p.x - pivotX(ref), p.y - pivotY))
        a = left ? clamp(a, -1.35, 0) : clamp(a, 0, 1.35)
        for i in g { th[i] = a; w[i] = 0 }
    }
    override func ended() {
        guard let g = grabbed else { return }
        grabbed = nil
        for i in g { w[i] = 0 }
    }
    override func update(_ dt: Double) {
        hitCooldown -= dt
        let steps = 10
        let h = dt / Double(steps)
        for _ in 0..<steps {
            for i in 0..<n where !(grabbed?.contains(i) ?? false) {
                w[i] += -15.5 * sin(th[i]) * h
                w[i] *= 1 - 0.035 * h
                th[i] += w[i] * h
            }
            collide()
        }
    }
    private func collide() {
        for _ in 0..<2 {
            for i in 0..<(n - 1) {
                let xi = pos(i).x, xj = pos(i + 1).x
                let overlap = r * 2 - (xj - xi)
                if overlap > 0 {
                    let vi = Double(L) * cos(th[i]) * w[i]
                    let vj = Double(L) * cos(th[i + 1]) * w[i + 1]
                    let gi = grabbed?.contains(i) ?? false
                    let gj = grabbed?.contains(i + 1) ?? false
                    if vi > vj && !(gi && gj) {
                        let t = w[i]; w[i] = w[i + 1]; w[i + 1] = t
                        let speed = abs(vi - vj) / Double(R)
                        if speed > 0.15 && hitCooldown <= 0 {
                            hitCooldown = 0.03
                            Haptics.shared.tick(min(1, speed / 2))
                            Synth.shared.tone(2200 + Double(i) * 150, 0.05, .sine, Float(min(0.22, speed * 0.1 + 0.05)))
                            sparks.burst(at: (pos(i) + pos(i + 1)) * 0.5, count: 3, speed: R * 0.015)
                        }
                    }
                    // push the balls apart
                    let d = Double(overlap / L) / 2
                    if !gi { th[i] -= d }
                    if !gj { th[i + 1] += d }
                }
            }
        }
    }
    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)
        var bar = Path()
        bar.move(to: CGPoint(x: -R * 0.75, y: pivotY))
        bar.addLine(to: CGPoint(x: R * 0.75, y: pivotY))
        g.stroke(bar, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        for i in 0..<n {
            let c = pos(i)
            var s = Path()
            s.move(to: CGPoint(x: pivotX(i), y: pivotY))
            s.addLine(to: c)
            ctx.stroke(s, with: .color(color.opacity(0.55)), lineWidth: 1.5)
            g.fill(circlePath(c, r), with: .radialGradient(
                Gradient(colors: [.white, color.opacity(0.85)]),
                center: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.3), startRadius: 0, endRadius: r * 1.5))
        }
        let resting = w.allSatisfy { abs($0) < 0.05 } && th.allSatisfy { abs($0) < 0.03 }
        if resting && grabbed == nil {
            label(ctx, "pull a ball and let go", size: R * 0.07, at: CGPoint(x: 0, y: R * 0.75), opacity: 0.55, color: color)
        }
    }
}
