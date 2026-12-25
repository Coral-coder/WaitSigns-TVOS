import CoreGraphics
import Foundation

/// The yule log's flames: a small hot-air simulation. Heat comes off the logs along the bottom, rises,
/// is stirred by the air it moves, and cools into tongues of flame. No recorded fire is played, so it
/// never repeats. The Android TV app has the same one (core/FireSim.kt); keep the two alike.
final class FireSim {
    static let w = 128, h = 84
    private static let n = w * h
    private static let scale = 2
    static let outW = w * scale, outH = h * scale

    private typealias Grid = UnsafeMutablePointer<Float>
    private let u = FireSim.grid(), v = FireSim.grid(), heat = FireSim.grid()
    private let a = FireSim.grid(), b = FireSim.grid(), c = FireSim.grid()
    private let pressure = FireSim.grid(), spread = FireSim.grid(), curl = FireSim.grid()
    private var time: Float = 0
    private var random: UInt64

    /// How much fire there is right now, roughly 0...1; the light on the bricks follows it.
    private(set) var strength: Float = 0

    init(seed: UInt64) { random = seed | 1 }

    deinit {
        for g in [u, v, heat, a, b, c, pressure, spread, curl] { g.deallocate() }
    }

    private static func grid() -> Grid {
        let g = Grid.allocate(capacity: n)
        g.initialize(repeating: 0, count: n)
        return g
    }

    private func next() -> Float {
        random ^= random << 13
        random ^= random >> 7
        random ^= random << 17
        return Float(random >> 40) / Float(1 << 24)
    }

    /// One thirtieth of a second.
    func step() {
        time += 1
        feed()
        push()
        settle()
        carry()
    }

    /// Heat comes off the logs in patches that wander along them.
    private func feed() {
        let w = Self.w
        for x in 6..<(w - 6) {
            let fx = Float(x)
            let cx = (fx - Float(w) / 2) / (Float(w) * 0.36)
            let round = 1 - cx * cx
            if round <= 0 { continue }
            let env = round.squareRoot()
            let n = Self.noise(fx * 0.11, time * 0.022) * 0.65 + Self.noise(fx * 0.27 + 50, time * 0.05) * 0.35
            let s = min(1, (n - 0.27) * 2.6 * env)
            if s <= 0 { continue }
            let top = 2 + Int(3.5 * env)
            for y in 1...top {
                let i = x + y * w
                let t = s * (0.85 + 0.3 * next())
                if t > heat[i] {
                    heat[i] += (t - heat[i]) * 0.55
                    if v[i] < s { v[i] = s }
                }
            }
        }
    }

    /// Hot air rises, eddies keep turning, and a wandering draught leans the flames.
    private func push() {
        let w = Self.w, h = Self.h
        for y in 1..<(h - 1) {
            for i in (y * w + 1)..<(y * w + w - 1) {
                curl[i] = 0.5 * (v[i + 1] - v[i - 1] - u[i + w] + u[i - w])
            }
        }
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                let i = x + y * w
                let gx: Float = abs(curl[i + 1]) - abs(curl[i - 1])
                let gy: Float = abs(curl[i + w]) - abs(curl[i - w])
                let e: Float = 0.12 * curl[i] / ((gx * gx + gy * gy).squareRoot() + 1e-4)
                u[i] += gy * e
                v[i] += 0.12 * heat[i] - gx * e
                if heat[i] > 0.03 {
                    let fx = Float(x), fy = Float(y)
                    let slow: Float = Self.noise(fx * 0.13, fy * 0.13 - time * 0.16) - 0.5
                    let quick: Float = Self.noise(fx * 0.31 + 9, fy * 0.31 - time * 0.4) - 0.5
                    u[i] += slow * 0.24 + quick * 0.12
                }
            }
        }
    }

    /// Air doesn't pile up: takes out whatever the pushes squeezed together.
    private func settle() {
        let w = Self.w, h = Self.h, p = pressure
        for y in 1..<(h - 1) {
            for i in (y * w + 1)..<(y * w + w - 1) {
                let across: Float = u[i + 1] - u[i - 1]
                let up: Float = v[i + w] - v[i - w]
                spread[i] = -0.5 * (across + up)
            }
        }
        for _ in 0..<10 {
            for y in 1..<(h - 1) {
                for i in (y * w + 1)..<(y * w + w - 1) {
                    let sides: Float = p[i - 1] + p[i + 1]
                    let ends: Float = p[i - w] + p[i + w]
                    let even: Float = (spread[i] + sides + ends) * 0.25
                    p[i] += (even - p[i]) * 1.6
                }
            }
            for x in 0..<w {
                p[x] = p[x + w]
                p[x + (h - 1) * w] = 0
            }
            for y in 0..<h {
                p[y * w] = p[y * w + 1]
                p[y * w + w - 1] = p[y * w + w - 2]
            }
        }
        for y in 1..<(h - 1) {
            for i in (y * w + 1)..<(y * w + w - 1) {
                u[i] -= 0.5 * (p[i + 1] - p[i - 1])
                v[i] -= 0.5 * (p[i + w] - p[i - w])
            }
        }
    }

    /// Everything moves with the air, and heat fades on the way up.
    private func carry() {
        let w = Self.w, h = Self.h
        let fw = Float(w), fh = Float(h)
        for y in 1..<(h - 1) {
            for i in (y * w + 1)..<(y * w + w - 1) {
                let us: Float = u[i - 1] + u[i + 1] + u[i - w] + u[i + w]
                let vs: Float = v[i - 1] + v[i + 1] + v[i - w] + v[i + w]
                a[i] = u[i] + 0.12 * (us - 4 * u[i])
                b[i] = v[i] + 0.12 * (vs - 4 * v[i])
            }
        }
        c.update(from: heat, count: Self.n)
        var sum: Float = 0
        for y in 1..<(h - 1) {
            let high = Float(y) / fh
            for x in 1..<(w - 1) {
                let i = x + y * w
                let q: Float = (Float(x) - fw / 2) / (fw * 0.5)
                let sx: Float = min(max(Float(x) - a[i] + 0.35 * q * high, 0.5), fw - 1.5)
                let sy: Float = min(max(Float(y) - b[i] - (1 - q * q), 0.5), fh - 1.5)
                let xi = Int(sx), yi = Int(sy)
                let fx: Float = sx - Float(xi), fy: Float = sy - Float(yi)
                let j = xi + yi * w
                let k0: Float = (1 - fx) * (1 - fy), k1: Float = fx * (1 - fy)
                let k2: Float = (1 - fx) * fy, k3: Float = fx * fy
                let un: Float = a[j] * k0 + a[j + 1] * k1
                u[i] = (un + a[j + w] * k2 + a[j + w + 1] * k3) * 0.992
                let vn: Float = b[j] * k0 + b[j + 1] * k1
                v[i] = (vn + b[j + w] * k2 + b[j + w + 1] * k3) * 0.992
                var t: Float = c[j] * k0 + c[j + 1] * k1
                t += c[j + w] * k2 + c[j + w + 1] * k3
                let cool: Float = 0.052 * t * (1.15 - t) * (0.6 + 1.2 * high)
                t -= 0.010 + cool
                heat[i] = t > 0 ? t : 0
                sum += heat[i]
            }
        }
        for x in 0..<w {
            heat[x] = 0
            v[x] = 0
            heat[x + (h - 1) * w] = 0
            v[x + (h - 1) * w] = v[x + (h - 2) * w]
        }
        for y in 0..<h {
            u[y * w] = 0
            u[y * w + w - 1] = 0
        }
        strength += (min(1, sum / (Float(Self.n) * 0.12)) - strength) * 0.25
    }

    /// The flames on black, to be laid over the scene with a screen blend.
    func picture() -> CGImage? {
        let w = Self.w, h = Self.h, outW = Self.outW, outH = Self.outH
        var data = Data(count: outW * outH * 4)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt32.self)
            Self.colors.withUnsafeBufferPointer { colors in
                let last = colors.count - 1
                for y in 0..<outH {
                    let sy = Float(outH - 1 - y) / Float(Self.scale)
                    let yi = min(Int(sy), h - 2)
                    let fy = min(1, sy - Float(yi))
                    for x in 0..<outW {
                        let sx = Float(x) / Float(Self.scale)
                        let xi = min(Int(sx), w - 2)
                        let fx = min(1, sx - Float(xi))
                        let j = xi + yi * w
                        let low: Float = heat[j] * (1 - fx) + heat[j + 1] * fx
                        let high: Float = heat[j + w] * (1 - fx) + heat[j + w + 1] * fx
                        let t: Float = low * (1 - fy) + high * fy
                        out[x + y * outW] = colors[min(max(Int(t * Float(last)), 0), last)]
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        // Each pixel is 0xFFRRGGBB in a little-endian word: blue, green, red, unused in memory.
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
        return CGImage(width: outW, height: outH, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outW * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Black, deep red, orange, yellow, nearly white.
    private static let colors: [UInt32] = {
        let stops: [[Float]] = [
            [0, 0, 0, 0], [0.10, 0.10, 0.012, 0], [0.22, 0.55, 0.09, 0.01], [0.38, 0.95, 0.30, 0.03],
            [0.55, 1, 0.55, 0.08], [0.75, 1, 0.78, 0.22], [1, 1, 0.92, 0.42],
        ]
        return (0..<1024).map { i in
            let t = Float(i) / 1023
            var s = 0
            while s < stops.count - 2 && t > stops[s + 1][0] { s += 1 }
            let from = stops[s], to = stops[s + 1]
            let f = (t - from[0]) / (to[0] - from[0])
            var color: UInt32 = 0xFF
            for k in 1...3 {
                let q = from[k] + (to[k] - from[k]) * f
                color = (color << 8) | UInt32(q * 255)
            }
            return color
        }
    }()

    @inline(__always)
    private static func hash(_ x: Int32, _ y: Int32) -> Float {
        var h = UInt32(bitPattern: x &* 374_761_393 &+ y &* 668_265_263)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFFFF) / Float(0x1000000)
    }

    /// Smooth random hills between 0 and 1.
    @inline(__always)
    private static func noise(_ x: Float, _ y: Float) -> Float {
        let xf = x.rounded(.down), yf = y.rounded(.down)
        let xi = Int32(xf), yi = Int32(yf)
        var fx = x - xf, fy = y - yf
        fx = fx * fx * (3 - 2 * fx)
        fy = fy * fy * (3 - 2 * fy)
        let low: Float = hash(xi, yi) * (1 - fx) + hash(xi + 1, yi) * fx
        let high: Float = hash(xi, yi + 1) * (1 - fx) + hash(xi + 1, yi + 1) * fx
        return low * (1 - fy) + high * fy
    }
}
