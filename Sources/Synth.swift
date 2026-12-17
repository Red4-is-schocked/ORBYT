import AVFoundation

/// Makes every sound in code, so the app needs no audio files.
final class Synth {
    static let shared = Synth()
    enum Wave { case sine, square, triangle, saw }

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private let rate = 44100.0
    private let format: AVAudioFormat

    private init() {
        format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        for _ in 0..<10 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    var enabled: Bool { UserDefaults.standard.object(forKey: "sound") as? Bool ?? true }

    private func buffer(_ dur: Double) -> AVAudioPCMBuffer? {
        let n = AVAudioFrameCount(max(1, dur * rate))
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { return nil }
        b.frameLength = n
        return b
    }

    func tone(_ freq: Double, _ dur: Double = 0.05, _ wave: Wave = .sine, _ vol: Float = 0.15, to freq2: Double? = nil) {
        guard enabled, let b = buffer(dur), let data = b.floatChannelData?[0] else { return }
        let n = Int(b.frameLength)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / Double(n)
            var f = freq
            if let f2 = freq2 { f = freq * pow(f2 / freq, t) }
            phase += f / rate
            let x = phase - floor(phase)
            let s: Double
            switch wave {
            case .sine: s = sin(2 * Double.pi * x)
            case .square: s = x < 0.5 ? 1 : -1
            case .triangle: s = 4 * abs(x - 0.5) - 1
            case .saw: s = 2 * x - 1
            }
            let env = pow(1 - t, 2) * min(1, Double(i) / 40)
            data[i] = Float(s * env) * vol
        }
        play(b)
    }

    func noise(_ dur: Double = 0.35, _ vol: Float = 0.3) {
        guard enabled, let b = buffer(dur), let data = b.floatChannelData?[0] else { return }
        let n = Int(b.frameLength)
        var prev: Float = 0
        for i in 0..<n {
            let w = Float.random(in: -1...1)
            let env = pow(1 - Float(i) / Float(n), 3)
            data[i] = (w - prev) * env * vol
            prev = w
        }
        play(b)
    }

    private func play(_ b: AVAudioPCMBuffer) {
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        let p = players[next]
        next = (next + 1) % players.count
        p.scheduleBuffer(b, at: nil, options: .interrupts, completionHandler: nil)
        if !p.isPlaying { p.play() }
    }
}
