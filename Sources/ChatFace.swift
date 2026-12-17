import SwiftUI

func orbyHeartPath(center c: CGPoint, size s: CGFloat) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: c.x, y: c.y + s * 0.9))
    p.addCurve(to: CGPoint(x: c.x - s, y: c.y - s * 0.2),
               control1: CGPoint(x: c.x - s * 0.2, y: c.y + s * 0.55), control2: CGPoint(x: c.x - s, y: c.y + s * 0.3))
    p.addCurve(to: CGPoint(x: c.x, y: c.y - s * 0.35),
               control1: CGPoint(x: c.x - s, y: c.y - s * 0.8), control2: CGPoint(x: c.x - s * 0.2, y: c.y - s * 0.85))
    p.addCurve(to: CGPoint(x: c.x + s, y: c.y - s * 0.2),
               control1: CGPoint(x: c.x + s * 0.2, y: c.y - s * 0.85), control2: CGPoint(x: c.x + s, y: c.y - s * 0.8))
    p.addCurve(to: CGPoint(x: c.x, y: c.y + s * 0.9),
               control1: CGPoint(x: c.x + s, y: c.y + s * 0.3), control2: CGPoint(x: c.x + s * 0.2, y: c.y + s * 0.55))
    p.closeSubpath()
    return p
}

/// Orby's face. It shows the emotion of the latest answer, blinks, looks at your finger and "talks".
final class OrbyFaceSim: ToySim {
    nonisolated(unsafe) let model = OrbyModel.shared
    var shown: OrbyEmotion = .neutral
    var changedAt = 0.0
    var eye: CGPoint = .zero
    var blink = 0.0
    var nextBlink = 2.0
    var talk = 0.0

    override func began(_ p: CGPoint) {
        model.touch()
        model.emotion = model.emotion == .sleepy ? .surprised : .happy
        model.resetAt = model.now + 2.5
        sparks.burst(at: p, count: 12, speed: R * 0.03)
        Haptics.shared.softTap()
        Synth.shared.tone(520, 0.12, .triangle, 0.14, to: 880)
    }

    override func update(_ dt: Double) {
        let now = model.now
        if model.resetAt > 0 && now > model.resetAt {
            model.resetAt = 0
            model.emotion = .neutral
        }
        if now - model.lastActivity > 45 && model.emotion != .sleepy && !model.thinking {
            model.emotion = .sleepy
        }
        if model.emotion != shown {
            shown = model.emotion
            changedAt = time
            sparks.burst(at: .zero, count: 10, speed: R * 0.02)
        }
        let wander = CGPoint(x: CGFloat(sin(time * 0.8)) * R * 0.025, y: CGFloat(cos(time * 0.6)) * R * 0.012)
        let target = down ? finger * 0.07 : wander
        eye = eye + (target - eye) * CGFloat(min(1, dt * 8))
        if time >= nextBlink {
            blink = 1
            nextBlink = time + Double.random(in: 2.5...5.5)
        }
        if blink > 0 { blink -= dt * 6 }
        talk = now < model.speakUntil ? abs(sin(time * 13)) : max(0, talk - dt * 6)
        if shown == .love && Double.random(in: 0...1) < dt * 2 {
            sparks.burst(at: CGPoint(x: CGFloat.random(in: -R * 0.6...R * 0.6), y: R * 0.4), count: 1, speed: R * 0.01)
        }
    }

    // MARK: drawing helpers

    private func eyeShape(_ g: GraphicsContext, _ c: CGPoint, w: CGFloat, h: CGFloat, tint: Color) {
        g.fill(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - h, width: w * 2, height: h * 2)), with: .color(tint))
        if h > R * 0.07 {
            g.fill(circlePath(CGPoint(x: c.x - w * 0.3, y: c.y - h * 0.35), w * 0.28), with: .color(Color.white.opacity(0.9)))
        }
    }

    private func mouthShape(_ g: GraphicsContext, y: CGFloat, w: CGFloat, curve: CGFloat, open: CGFloat, tint: Color) {
        var p = Path()
        p.move(to: CGPoint(x: -w, y: y))
        p.addQuadCurve(to: CGPoint(x: w, y: y), control: CGPoint(x: 0, y: y + curve))
        if open > 0.06 {
            p.addQuadCurve(to: CGPoint(x: -w, y: y), control: CGPoint(x: 0, y: y + curve + open * R * 0.34))
            p.closeSubpath()
            g.fill(p, with: .color(tint))
        } else {
            g.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
    }

    private func line(_ g: GraphicsContext, _ a: CGPoint, _ b: CGPoint, tint: Color) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        g.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
    }

    private func cheeks(_ g: GraphicsContext, _ amount: Double) {
        for s in [-1.0, 1.0] {
            var c = g
            c.opacity = amount
            c.fill(Path(ellipseIn: CGRect(x: CGFloat(s) * R * 0.42 - R * 0.09, y: R * 0.12, width: R * 0.18, height: R * 0.09)),
                   with: .color(Color(hex: 0xFF8FB5)))
        }
    }

    override func draw(_ ctx: inout GraphicsContext) {
        let tint = shown.tint
        let age = time - changedAt
        let pop = 1 + 0.08 * sin(age * 16) * exp(-age * 4)
        var c = ctx
        c.scaleBy(x: CGFloat(pop), y: CGFloat(pop))
        if shown == .laughing {
            c.translateBy(x: CGFloat(sin(time * 28)) * R * 0.006, y: CGFloat(cos(time * 31)) * R * 0.006)
        }
        var g = c
        g.addFilter(.shadow(color: tint, radius: 12))

        let lc = CGPoint(x: -R * 0.3, y: -R * 0.1)
        let rc = CGPoint(x: R * 0.3, y: -R * 0.1)
        let h = CGFloat(max(0.08, abs(1 - blink * 2)))
        let open = CGFloat(talk)
        let look = eye * 0.6

        switch shown {
        case .neutral:
            eyeShape(g, lc + look, w: R * 0.12, h: R * 0.19 * h, tint: tint)
            eyeShape(g, rc + look, w: R * 0.12, h: R * 0.19 * h, tint: tint)
            mouthShape(g, y: R * 0.28, w: R * 0.15, curve: R * 0.06, open: open, tint: tint)

        case .happy:
            eyeShape(g, lc + look, w: R * 0.13, h: R * 0.2 * h, tint: tint)
            eyeShape(g, rc + look, w: R * 0.13, h: R * 0.2 * h, tint: tint)
            cheeks(c, 0.55)
            mouthShape(g, y: R * 0.26, w: R * 0.2, curve: R * 0.12, open: max(open, 0.25), tint: tint)

        case .excited:
            for p in [lc, rc] {
                var s = g
                s.translateBy(x: p.x, y: p.y)
                s.rotate(by: .radians(time * 1.5))
                s.fill(starPath(center: .zero, outer: R * 0.17, inner: R * 0.07), with: .color(tint))
            }
            mouthShape(g, y: R * 0.24, w: R * 0.2, curve: R * 0.1, open: 0.7 + open * 0.3, tint: tint)

        case .love:
            let beat = 1 + 0.12 * CGFloat(sin(time * 6))
            for p in [lc, rc] {
                g.fill(orbyHeartPath(center: p + look, size: R * 0.14 * beat), with: .color(tint))
            }
            cheeks(c, 0.7)
            mouthShape(g, y: R * 0.28, w: R * 0.12, curve: R * 0.08, open: open, tint: tint)

        case .laughing:
            for p in [lc, rc] {
                var arc = Path()
                arc.move(to: CGPoint(x: p.x - R * 0.13, y: p.y + R * 0.05))
                arc.addQuadCurve(to: CGPoint(x: p.x + R * 0.13, y: p.y + R * 0.05), control: CGPoint(x: p.x, y: p.y - R * 0.2))
                g.stroke(arc, with: .color(tint), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            mouthShape(g, y: R * 0.2, w: R * 0.24, curve: R * 0.1, open: 0.8 + 0.2 * open, tint: tint)
            let ty = CGFloat((time * 1.2).truncatingRemainder(dividingBy: 1))
            for s in [-1.0, 1.0] {
                var d = c
                d.opacity = Double(1 - ty)
                d.fill(circlePath(CGPoint(x: CGFloat(s) * R * 0.45, y: -R * 0.02 + ty * R * 0.25), R * 0.03), with: .color(Color(hex: 0x8FD8FF)))
            }

        case .surprised:
            for p in [lc, rc] {
                g.stroke(circlePath(p + look, R * 0.14), with: .color(tint), lineWidth: 5)
                g.fill(circlePath(p + look * 1.4, R * 0.05), with: .color(tint))
                line(g, CGPoint(x: p.x - R * 0.1, y: p.y - R * 0.28), CGPoint(x: p.x + R * 0.1, y: p.y - R * 0.3), tint: tint)
            }
            g.stroke(Path(ellipseIn: CGRect(x: -R * 0.07, y: R * 0.22, width: R * 0.14, height: R * 0.2 * (1 + open * 0.3))),
                     with: .color(tint), lineWidth: 5)

        case .thinking:
            let up = CGPoint(x: R * 0.05, y: -R * 0.05)
            eyeShape(g, lc + up + look, w: R * 0.1, h: R * 0.16 * h, tint: tint)
            eyeShape(g, rc + up + look, w: R * 0.1, h: R * 0.16 * h, tint: tint)
            line(g, CGPoint(x: rc.x - R * 0.12, y: rc.y - R * 0.3), CGPoint(x: rc.x + R * 0.12, y: rc.y - R * 0.36), tint: tint)
            line(g, CGPoint(x: -R * 0.1, y: R * 0.3), CGPoint(x: R * 0.12, y: R * 0.27), tint: tint)
            for i in 0..<3 {
                var d = c
                d.opacity = 0.3 + 0.7 * abs(sin(time * 3 - Double(i) * 0.7))
                d.fill(circlePath(CGPoint(x: R * 0.45 + CGFloat(i) * R * 0.09, y: -R * 0.5 - CGFloat(i) * R * 0.07),
                                  R * 0.03 + CGFloat(i) * R * 0.01), with: .color(tint))
            }

        case .sad:
            let drop = CGPoint(x: 0, y: R * 0.03)
            eyeShape(g, lc + drop + look, w: R * 0.12, h: R * 0.17 * h, tint: tint)
            eyeShape(g, rc + drop + look, w: R * 0.12, h: R * 0.17 * h, tint: tint)
            line(g, CGPoint(x: lc.x - R * 0.14, y: lc.y - R * 0.18), CGPoint(x: lc.x + R * 0.12, y: lc.y - R * 0.3), tint: tint)
            line(g, CGPoint(x: rc.x - R * 0.12, y: rc.y - R * 0.3), CGPoint(x: rc.x + R * 0.14, y: rc.y - R * 0.18), tint: tint)
            mouthShape(g, y: R * 0.34, w: R * 0.13, curve: -R * 0.1, open: 0, tint: tint)
            let ty = CGFloat((time * 0.5).truncatingRemainder(dividingBy: 1))
            var tear = c
            tear.opacity = Double(1 - ty)
            tear.fill(circlePath(CGPoint(x: lc.x - R * 0.05, y: lc.y + R * 0.18 + ty * R * 0.35), R * 0.03), with: .color(Color(hex: 0x8FD8FF)))

        case .confused:
            eyeShape(g, lc + look, w: R * 0.09, h: R * 0.13 * h, tint: tint)
            eyeShape(g, rc + look, w: R * 0.14, h: R * 0.21 * h, tint: tint)
            line(g, CGPoint(x: rc.x - R * 0.12, y: rc.y - R * 0.3), CGPoint(x: rc.x + R * 0.12, y: rc.y - R * 0.38), tint: tint)
            var wave = Path()
            let steps = 24
            for k in 0...steps {
                let t = CGFloat(k) / CGFloat(steps)
                let pt = CGPoint(x: -R * 0.16 + t * R * 0.32, y: R * 0.3 + CGFloat(sin(Double(t) * 3 * Double.pi)) * R * 0.03)
                if k == 0 { wave.move(to: pt) } else { wave.addLine(to: pt) }
            }
            g.stroke(wave, with: .color(tint), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            label(ctx, "?", size: R * 0.2, at: CGPoint(x: R * 0.5, y: -R * 0.5 + CGFloat(sin(time * 3)) * R * 0.03), opacity: 0.9, color: tint)

        case .sleepy:
            for p in [lc, rc] {
                var arc = Path()
                arc.move(to: CGPoint(x: p.x - R * 0.13, y: p.y))
                arc.addQuadCurve(to: CGPoint(x: p.x + R * 0.13, y: p.y), control: CGPoint(x: p.x, y: p.y + R * 0.13))
                g.stroke(arc, with: .color(tint), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            let breathe = CGFloat(0.6 + 0.4 * sin(time * 1.6))
            g.fill(Path(ellipseIn: CGRect(x: -R * 0.04 * breathe, y: R * 0.26, width: R * 0.08 * breathe, height: R * 0.07 * breathe)), with: .color(tint))
            for i in 0..<3 {
                let t = CGFloat(((time * 0.4) + Double(i) * 0.33).truncatingRemainder(dividingBy: 1))
                label(ctx, "z", size: R * (0.08 + 0.04 * CGFloat(i)), at: CGPoint(x: R * 0.4 + t * R * 0.15, y: -R * 0.3 - t * R * 0.3),
                      opacity: Double(1 - t), color: tint)
            }
        }
    }
}
