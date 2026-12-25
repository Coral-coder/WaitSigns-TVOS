import Foundation

/// Puts the crackles and the roar together, one short piece of sound at a time. The Android app's FireMixer.kt is
/// the same. `mix` runs on the sound system's own thread, so nothing in it waits or makes anything new.
final class FireMixer: @unchecked Sendable {
    static let rate = 44100.0
    private struct Voice {
        var from = 0, count = 0, done = 0
        var at = 0.0
        var left: Float = 0, right: Float = 0
    }

    private let lock = NSLock()
    private var wave: [Float] = []
    private var grains: [Noise: [(Int, Int)]] = [:]
    /// Set from outside, and taken in by the sound thread when it next comes round.
    private var arriving: [Voice] = []
    private var voices = [Voice](repeating: Voice(), count: 64)
    private var wanted: Float = 0
    private var rng = Chance(7)
    /// The sound thread's own.
    private var drift = Chance(8)
    private var last = -1

    private var strength: Float = 0, level: Float = 0, gain: Float = 0, closing = false, closed = false
    private var noise: UInt32 = 0x2545F491
    private var low1: Float = 0, low2: Float = 0, low3: Float = 0, mid1: Float = 0, mid2: Float = 0, high1: Float = 0
    private var sway: Float = 0, swayTo: Float = 0, swayLeft = 0

    /// `wav` is a plain 16-bit mono WAV; the sound starts after its 44-byte heading.
    func load(wav: Data, index: Data) throws {
        let list = try JSONDecoder().decode([String: [[Int]]].self, from: index)
        let n = (wav.count - 44) / 2
        var w = [Float](repeating: 0, count: n)
        wav.withUnsafeBytes { raw in
            for i in 0..<n { w[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: 44 + i * 2, as: Int16.self))) / 32768 }
        }
        lock.withLock {
            wave = w
            for k in Noise.allCases { grains[k] = (list[k.rawValue] ?? []).map { ($0[0], $0[1]) } }
            arriving.reserveCapacity(64)
        }
    }

    func roar(_ strength: Float) { lock.withLock { wanted = strength } }
    func close() { lock.withLock { closing = true } }

    /// Sets `cue` to be heard at `at`, seconds on the clock that `mix` is given.
    func add(_ cue: Cue, at: Double) {
        lock.withLock {
            guard let all = grains[cue.noise], !all.isEmpty, arriving.count < 60 else { return }
            // The harder it cracked, the later in the list; never the same one twice running.
            let s: Double
            switch cue.noise {
            case .tick: s = Double(cue.strength) / 0.20
            case .pop: s = (Double(cue.strength) - 0.20) / 0.38
            case .snap: s = (Double(cue.strength) - 0.58) / 0.42
            default: s = rng.next()
            }
            var i = min(all.count - 1, max(0, Int(s * Double(all.count) + rng.next() * 3 - 1.5)))
            if all[i].0 == last, all.count > 1 { i = (i + 1) % all.count }
            last = all[i].0
            let base: Float
            switch cue.noise {
            case .tick: base = 0.10 + 0.9 * cue.strength
            case .pop: base = 0.26 + 0.55 * cue.strength
            case .snap: base = 0.55 + 0.40 * cue.strength
            case .land: base = 0.95 * cue.strength
            case .break: base = 0.80
            }
            let loud = base * Float(0.85 + 0.3 * rng.next()) * 1.30
            // It comes from where it is in the hearth, gently: this is a fireplace across a room.
            let p = (0.5 + min(1, max(-1, Double(cue.side) / 0.5)) * 0.26) * .pi / 2
            arriving.append(Voice(from: all[i].0, count: all[i].1, at: at, left: loud * Float(cos(p)), right: loud * Float(sin(p))))
        }
    }

    /// Adds nothing to what is there: fills `left` and `right` with `n` samples, the first heard at `heard`.
    func mix(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int, heard: Double, rate: Double = FireMixer.rate) {
        for i in 0..<n { left[i] = 0; right[i] = 0 }
        if lock.try() {
            for v in arriving {
                if let free = voices.firstIndex(where: { $0.done >= $0.count }) { voices[free] = v }
            }
            arriving.removeAll(keepingCapacity: true)
            strength = min(1.2, wanted)
            closed = closing
            lock.unlock()
        }
        wave.withUnsafeBufferPointer { w in
            for k in voices.indices where voices[k].done < voices[k].count {
                let v = voices[k]
                var i = v.done > 0 ? 0 : Int(max(0, (v.at - heard) * rate))
                if i >= n { continue }
                // Far too late to belong to what is on the screen: let it go.
                if v.done == 0, heard - v.at > 0.25 { voices[k].done = v.count; continue }
                var done = v.done
                while i < n, done < v.count {
                    let s = w[v.from + done]
                    left[i] += s * v.left
                    right[i] += s * v.right
                    done += 1
                    i += 1
                }
                voices[k].done = done
            }
        }
        let to: Float = closed ? 0 : 1, quick: Float = closed ? 0.002 : 0.00004
        for i in 0..<n {
            level += (strength - level) * 0.00012
            gain += (to - gain) * quick
            if swayLeft <= 0 { swayTo = Float(drift.next()); swayLeft = 3000 + Int(drift.next() * 9000) }
            swayLeft -= 1
            sway += (swayTo - sway) * 0.0002
            noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5
            let w = Float(Int32(bitPattern: noise)) / 2147483648
            // A low flutter, a breath in the middle, and a faint hiss from the embers.
            low1 += (w - low1) * 0.012; low2 += (low1 - low2) * 0.012; low3 += (low2 - low3) * 0.0022
            mid1 += (w - mid1) * 0.075; mid2 += (mid1 - mid2) * 0.030
            high1 += (w - high1) * 0.45
            let body = (0.25 + 0.75 * level) * (0.70 + 0.60 * sway)
            let roar = (low2 - low3) * 1.55 * body + (mid1 - mid2) * 0.050 * body + (w - high1) * 0.0045 * (0.4 + 0.6 * level)
            let wide = (mid1 - mid2) * 0.012 * body
            left[i] = tanhf((left[i] + roar + wide) * gain)
            right[i] = tanhf((right[i] + roar - wide) * gain)
        }
    }
}
