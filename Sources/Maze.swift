import SwiftUI
import CoreMotion

/// Shared gyroscope / accelerometer reader.
final class Motion {
    static let shared = Motion()
    private let manager = CMMotionManager()
    private var users = 0

    func start() {
        users += 1
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates()
    }

    func stop() {
        users = max(0, users - 1)
        if users == 0 { manager.stopDeviceMotionUpdates() }
    }

    /// Which way "down" is on the screen: x to the right, y towards the bottom.
    var gravity: CGPoint? {
        guard let g = manager.deviceMotion?.gravity else { return nil }
        return CGPoint(x: CGFloat(g.x), y: CGFloat(-g.y))
    }
}

func angleDiff(_ a: Double, _ b: Double) -> Double { atan2(sin(a - b), cos(a - b)) }

// MARK: - 8. Tilt maze

/// A round maze: tilt the phone to roll the ball through the gaps into the glowing centre.
/// Everything is measured in units of the screen radius, so it works on any iPhone size.
final class MazeSim: ToySim {
    let rings: [CGFloat] = [0.86, 0.66, 0.47, 0.28]   // ring 0 is the closed outer wall
    var gaps: [Double] = []      // gap angle for each ring (ring 0 has none)
    var walls: [Double] = []     // one blocking wall in each lane between two rings
    let gapHalf = 0.34
    let br: CGFloat = 0.045      // ball radius

    var p: CGPoint = .zero
    var v: CGPoint = .zero
    var level = max(1, UserDefaults.standard.integer(forKey: "mazeLevel"))   // your progress is saved
    var startTime = 0.0
    var won = false
    var winTime = 0.0
    var lastTime = 0.0
    var best = UserDefaults.standard.double(forKey: "mazeBest")
    var hitCooldown = 0.0

    override init(color: Color) {
        super.init(color: color)
        newMaze()
        Motion.shared.start()
    }

    deinit { Motion.shared.stop() }

    func newMaze() {
        let startAngle = Double.random(in: 0..<(2 * Double.pi))
        var entry = startAngle
        gaps = [0]
        walls = []
        for _ in 1..<rings.count {
            let gap = entry + Double.random(in: 1.5...4.8)
            // the wall sits on the short way between where you enter a lane and its exit,
            // so you always have to roll the long way round
            walls.append(entry + angleDiff(gap, entry) / 2)
            gaps.append(gap)
            entry = gap
        }
        let lane = (rings[0] + rings[1]) / 2
        p = CGPoint(x: CGFloat(cos(startAngle)) * lane, y: CGFloat(sin(startAngle)) * lane)
        v = .zero
        startTime = time
        won = false
        flash = 0.35
    }

    override func update(_ dt: Double) {
        hitCooldown -= dt
        if won {
            if time - winTime > 1.4 {
                level += 1
                UserDefaults.standard.set(level, forKey: "mazeLevel")
                newMaze()
            }
            return
        }
        var g = Motion.shared.gravity ?? .zero
        // no gyroscope (simulator): drag your finger to tilt instead
        if Motion.shared.gravity == nil && down { g = finger * (1 / max(R, 1)) }

        let steps = 4
        let h = CGFloat(dt) / CGFloat(steps)
        for _ in 0..<steps {
            v = v + g * (2.4 * h)
            v = v * CGFloat(pow(0.45, Double(h)))
            step(h)
        }
        if v.length > 0.25 { sparks.burst(at: p * R, count: 1, speed: R * 0.003) }

        if p.length < 0.09 {
            won = true
            winTime = time
            lastTime = time - startTime
            if best == 0 || lastTime < best {
                best = lastTime
                UserDefaults.standard.set(best, forKey: "mazeBest")
            }
            flash = 0.7
            sparks.burst(at: .zero, count: 50, speed: R * 0.05)
            Haptics.shared.success()
            for (i, f) in [523.0, 659.0, 784.0, 1047.0].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.09) {
                    Synth.shared.tone(f, 0.18, .triangle, 0.13)
                }
            }
        }
    }

    private func step(_ h: CGFloat) {
        let old = p
        let np = p + v * h
        var r1 = max(np.length, 0.0001)
        var t1 = Double(atan2(np.y, np.x))
        let r0 = old.length
        let t0 = Double(atan2(old.y, old.x))

        // split the speed into "towards/away from centre" and "around the circle"
        var ur = CGPoint(x: CGFloat(cos(t1)), y: CGFloat(sin(t1)))
        var ut = CGPoint(x: -ur.y, y: ur.x)
        var vr = v.x * ur.x + v.y * ur.y
        var vt = v.x * ut.x + v.y * ut.y
        var impact: CGFloat = 0

        // ring walls
        for (i, rr) in rings.enumerated() {
            let inGap = i > 0 && abs(angleDiff(t1, gaps[i])) < gapHalf - Double(br / rr)
            if inGap { continue }
            if r0 >= rr && r1 < rr + br {
                r1 = rr + br
                if vr < 0 { impact = max(impact, -vr); vr = -vr * 0.3 }
            } else if r0 < rr && r1 > rr - br {
                r1 = rr - br
                if vr > 0 { impact = max(impact, vr); vr = -vr * 0.3 }
            }
        }

        // straight walls across each lane
        for (i, w) in walls.enumerated() {
            let outer = rings[i], inner = rings[i + 1]
            guard r1 > inner - br && r1 < outer + br else { continue }
            let d1 = angleDiff(t1, w)
            if abs(CGFloat(d1)) * r1 < br {
                let side: Double = angleDiff(t0, w) >= 0 ? 1 : -1
                t1 = w + side * Double(br / r1)
                if vt * CGFloat(side) < 0 { impact = max(impact, abs(vt)); vt = -vt * 0.3 }
            }
        }

        ur = CGPoint(x: CGFloat(cos(t1)), y: CGFloat(sin(t1)))
        ut = CGPoint(x: -ur.y, y: ur.x)
        p = ur * r1
        v = ur * vr + ut * vt

        if impact > 0.2 && hitCooldown <= 0 {
            hitCooldown = 0.08
            Haptics.shared.tick(Double(min(1, impact / 1.2)))
            Synth.shared.tone(140 + Double(impact) * 80, 0.06, .sine, Float(min(0.25, impact * 0.2)))
        }
    }

    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)

        // goal
        let pulse = 1 + 0.15 * CGFloat(sin(time * 4))
        var goal = ctx
        goal.addFilter(.shadow(color: color, radius: 18))
        goal.fill(circlePath(.zero, R * 0.075 * pulse), with: .color(color.opacity(0.9)))

        // rings with gaps
        for (i, rr) in rings.enumerated() {
            var path = Path()
            let start = i == 0 ? 0 : gaps[i] + gapHalf
            let end = i == 0 ? 2 * Double.pi : gaps[i] - gapHalf + 2 * Double.pi
            let n = 90
            for k in 0...n {
                let a = start + (end - start) * Double(k) / Double(n)
                let pt = CGPoint(x: CGFloat(cos(a)) * rr * R, y: CGFloat(sin(a)) * rr * R)
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        }
        // lane walls
        for (i, w) in walls.enumerated() {
            var path = Path()
            path.move(to: CGPoint(x: CGFloat(cos(w)) * rings[i + 1] * R, y: CGFloat(sin(w)) * rings[i + 1] * R))
            path.addLine(to: CGPoint(x: CGFloat(cos(w)) * rings[i] * R, y: CGFloat(sin(w)) * rings[i] * R))
            g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        }

        // ball
        if !won {
            var b = ctx
            b.addFilter(.shadow(color: .white, radius: 8))
            b.fill(circlePath(p * R, br * R), with: .radialGradient(
                Gradient(colors: [.white, Color.white.opacity(0.75)]),
                center: p * R + CGPoint(x: -br * R * 0.3, y: -br * R * 0.3), startRadius: 0, endRadius: br * R * 1.3))
        } else {
            label(ctx, "Level \(level) done!", size: R * 0.09, at: CGPoint(x: 0, y: -R * 0.16))
            label(ctx, String(format: "%.1fs", lastTime), size: R * 0.08, at: CGPoint(x: 0, y: R * 0.16), opacity: 0.8, color: color)
        }

        // level + timer in the outer rim
        let t = won ? lastTime : time - startTime
        let bestText = best > 0 ? String(format: " · best %.1fs", best) : ""
        label(ctx, "Lv \(level) · " + String(format: "%.1fs", t) + bestText,
              size: R * 0.055, at: CGPoint(x: 0, y: -R * 0.93), opacity: 0.6, color: color)
    }
}
