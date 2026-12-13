import AVFoundation

/// Record noises, made in code so the project ships no audio files:
/// a needle drop, a needle lift, and surface crackle between songs.
@MainActor
final class VinylSounds {
    static let shared = VinylSounds()

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Defaults.lpSounds) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Defaults.lpSounds)
            if !newValue { stopCrackle(fade: false) }
        }
    }

    private static let rate = 44_100.0
    private let engine = AVAudioEngine()
    private let clicks = AVAudioPlayerNode()
    private let surface = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    private lazy var dropSound = Self.drop(format)
    private lazy var liftSound = Self.lift(format)
    private lazy var crackleLoop = Self.crackle(format, seconds: 3)
    private var fade: Timer?
    private var idle: Timer?

    private init() {
        engine.attach(clicks)
        engine.attach(surface)
        engine.connect(clicks, to: engine.mainMixerNode, format: format)
        engine.connect(surface, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.6
    }

    func needleDown() { play(dropSound) }
    func needleUp() { play(liftSound) }

    /// Surface noise while the next record is being put on.
    func startCrackle() {
        guard enabled, run() else { return }
        fade?.invalidate()
        surface.volume = 1
        if !surface.isPlaying {
            surface.scheduleBuffer(crackleLoop, at: nil, options: .loops)
            surface.play()
        }
    }

    /// Lets the crackle run on into the lead-in groove, then fades it out.
    func stopCrackle(fade slowly: Bool = true) {
        fade?.invalidate()
        guard surface.isPlaying else { return }
        guard slowly else {
            surface.stop()
            sleepSoon()
            return
        }
        fade = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                self.surface.volume -= 1 / 45
                if self.surface.volume <= 0 {
                    timer.invalidate()
                    self.surface.stop()
                    self.sleepSoon()
                }
            }
        }
    }

    private func play(_ buffer: AVAudioPCMBuffer) {
        guard enabled, run() else { return }
        clicks.scheduleBuffer(buffer, at: nil)
        clicks.play()
        sleepSoon()
    }

    private func run() -> Bool {
        idle?.invalidate()
        if engine.isRunning { return true }
        do {
            try engine.start()
            return true
        } catch {
            log.error("LP sound failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// The audio device is released while nothing plays.
    private func sleepSoon() {
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.surface.isPlaying else { return }
                self.clicks.stop()
                self.engine.pause()
            }
        }
    }

    // MARK: Synthesis

    private static func buffer(_ format: AVAudioFormat, seconds: Double, _ fill: (Int, inout [Float]) -> Void) -> AVAudioPCMBuffer {
        let count = Int(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        var samples = [Float](repeating: 0, count: count)
        fill(count, &samples)
        for i in 0..<count { buffer.floatChannelData![0][i] = max(-1, min(1, samples[i])) }
        return buffer
    }

    /// One dust pop: a short burst of noise that dies away within a few milliseconds.
    private static func pop(_ samples: inout [Float], at start: Int, level: Float, length: Int, rng: inout SystemRandomNumberGenerator) {
        var last: Float = 0
        for k in 0..<length where start + k < samples.count {
            let decay = exp(-Float(k) / Float(length) * 5)
            // Lightly smoothed so it reads as a crackle, not a digital tick.
            last = last * 0.35 + Float.random(in: -1...1, using: &rng) * 0.65
            samples[start + k] += last * level * decay
        }
    }

    /// The stylus touching down: a soft low thump, a click and a few pops.
    private static func drop(_ format: AVAudioFormat) -> AVAudioPCMBuffer {
        buffer(format, seconds: 0.5) { count, s in
            var rng = SystemRandomNumberGenerator()
            for i in 0..<Int(0.16 * rate) {
                let t = Double(i) / rate
                s[i] += Float(sin(2 * .pi * 55 * t) * exp(-t * 30)) * 0.45
            }
            pop(&s, at: 0, level: 0.5, length: 90, rng: &rng)
            for _ in 0..<5 {
                pop(&s, at: Int.random(in: 2000..<count - 400, using: &rng), level: .random(in: 0.05...0.18, using: &rng),
                    length: .random(in: 40...120, using: &rng), rng: &rng)
            }
        }
    }

    /// The stylus coming up: a single dry click.
    private static func lift(_ format: AVAudioFormat) -> AVAudioPCMBuffer {
        buffer(format, seconds: 0.12) { _, s in
            var rng = SystemRandomNumberGenerator()
            pop(&s, at: 0, level: 0.3, length: 60, rng: &rng)
        }
    }

    /// Faint hiss with random pops; loops without a seam because both ends are quiet hiss.
    private static func crackle(_ format: AVAudioFormat, seconds: Double) -> AVAudioPCMBuffer {
        buffer(format, seconds: seconds) { count, s in
            var rng = SystemRandomNumberGenerator()
            var low: Float = 0
            for i in 0..<count {
                low = low * 0.92 + Float.random(in: -1...1, using: &rng) * 0.08
                s[i] = low * 0.05
            }
            for _ in 0..<Int(seconds * 22) {
                let level = Float.random(in: 0...1, using: &rng)
                pop(&s, at: Int.random(in: 0..<count - 300, using: &rng), level: 0.03 + level * level * 0.3,
                    length: .random(in: 20...140, using: &rng), rng: &rng)
            }
        }
    }
}
