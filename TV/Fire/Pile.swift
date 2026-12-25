import Foundation
import simd

/// Eased step from 0 at `a` to 1 at `b`.
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

/// One log. Metres: x across the hearth, y away from you, z up.
struct Log {
    let seed: Double
    /// Its radius when new, and half its length.
    let r0: Double
    let half: Double
    /// Where it will burn through, along its length from the middle.
    let cut: Double
    /// Its two ends, and the two sides of the place where it burns through; and where those were a moment ago.
    var p: [SIMD3<Double>]
    var o: [SIMD3<Double>]
    var age: Double
    var broke = false
    var brokeAt = 0.0
    var roll = 0.0
    var spin = 0.0
    var down = true
    /// It is being burnt through while you wait, or is set light to by one that is.
    var racing = false

    init(seed: Double, yaw: Double, at: SIMD3<Double>, age: Double = 0) {
        self.seed = seed
        self.age = age
        r0 = 0.083 + 0.008 * seed
        half = 0.425 + 0.02 * (seed * 7.3).truncatingRemainder(dividingBy: 1)
        cut = 0.05 * sin(seed * 40)
        let d = SIMD3(cos(yaw), sin(yaw), 0) * half
        p = [at - d, at, at, at + d]
        o = p
    }

    /// The radius it has left.
    var left: Double { r0 * (1 - 0.14 * ease(0.10, 0.50, age) - 0.50 * ease(0.50, 0.97, age)) * (1 - ease(1.0, 1.05, age)) }
    var hot: Double { ease(0, 0.05, age) * (1 - 0.55 * ease(0.85, 1.0, age)) }
    /// When it will burn through, as a share of its life.
    var breaksAt: Double { 0.62 + 0.10 * seed }
    /// Where the cut is, from one end to the other.
    var share: Double { (cut + half) / (2 * half) }
}

/// Plain, seeded chance, so a fire can be run again exactly.
struct Chance {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> Double {
        s = s &+ 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / 9007199254740992
    }
}

/// The logs on the fire: how they fly, land, settle, burn, break and fall in. Each log keeps its own age and they
/// all burn at the same rate once they have caught. Nothing here draws; it says where the wood is and how far it has
/// burnt.
struct Pile {
    /// Seconds a log burns, from the first flame to ash.
    static let life = 3600.0
    /// The most logs on the fire at once.
    static let most = 7
    /// Pieces the shaders have room for: each log can break in two.
    static let pieces = most * 2
    /// Fours of numbers they are sent.
    static let numbers = pieces * 4 + 3
    private static let grate = 0.115, g = 9.8, h = 1.0 / 60

    /// Something that happened to the wood, where, and how hard (0...1).
    struct Event {
        let broke: Bool
        let at: SIMD3<Double>
        let strength: Double
    }

    private(set) var logs: [Log] = []
    /// Height of the coals and of the ash, in metres, and how hot the bed is.
    private(set) var coal = 0.036
    private(set) var ash = 0.006
    private(set) var heat = 0.95
    /// How deep the embers lie under ash, how far they are raked together, and where along x the poker has swept to.
    private(set) var cover = 0.0
    private(set) var heaped = 0.0
    private(set) var swept = 9.0
    /// How hot the embers still are under their ash, for hours after the last flame.
    private static let core = 0.8
    var events: [Event] = []
    /// Above zero while something is moving, so the picture of the wood has to keep up.
    private(set) var moving = 0.0
    /// Seconds since anything last landed or broke.
    private var rest = 9.0
    private var rng: Chance
    private var made = 0, touched = false
    /// Still just as it began.
    var isNew: Bool { made == 1 && !touched && logs.count == 1 && logs[0].age < 0.13 }

    /// Each log's own number. The half it falls in says which brand it would carry, turn and turn about.
    private mutating func number() -> Double {
        made += 1
        return (rng.next() + Double(1 - made % 2)) / 2
    }

    /// The logs a fire can begin with, by their number. The picture of each comes with the app, ready drawn (Art/Fire/opening.py).
    static let openings = [0.07, 0.23, 0.41]
    /// The one this fire began with.
    let first: Double

    init(seed: UInt64) {
        rng = Chance(seed)
        first = Self.openings[Int(seed % UInt64(Self.openings.count))]
        _ = number()
        // It begins with one log that has already caught.
        logs.append(Log(seed: first, yaw: 0.24, at: SIMD3(0, 0.02, Self.grate + 0.088), age: 0.12))
    }

    /// How many logs are still burning, or on their way in.
    var burning: Int { logs.filter { $0.age < 1 }.count }
    var isOut: Bool { burning == 0 }
    /// How tall the flames stand: the more wood is burning, the taller.
    var tall: Double {
        let on = logs.reduce(0) { $0 + ease(0, 0.06, $1.age) * (1 - ease(0.75, 1, $1.age)) }
        return min(1.2, 0.50 + 0.32 * min(1, on) + 0.06 * max(0, on - 1))
    }

    /// Throws a log in, harder for more `power` (0...1). False when the rack is full.
    mutating func toss(_ power: Double) -> Bool {
        guard burning < Self.most else { return false }
        let pw = min(1, max(0, power))
        let on = logs.filter { $0.age < 0.75 }
        func way(_ l: Log) -> Double { l.p[3].y > l.p[0].y ? 1 : -1 }
        let ty, sg: Double
        switch on.count {
        case 0: ty = 0.02; sg = rng.next() < 0.5 ? 1 : -1
        case 1: ty = on[0].p[1].y > 0 ? -0.095 : 0.105; sg = way(on[0])
        default:
            // Where it would lie lowest: in the gap between two, or across the lot.
            var best = (z: 9.0, y: 0.0)
            for i in 0...13 {
                let y = -0.10 + 0.02 * Double(i)
                var z = Self.grate + 0.088
                for l in on {
                    let d = abs(l.p[1].y - y), r = l.left + 0.088
                    if d < r { z = max(z, max(l.p[1].z, l.p[2].z) + (r * r - d * d).squareRoot()) }
                }
                z += 0.12 * abs(y - 0.02) + 0.015 * rng.next()
                if z < best.z { best = (z, y) }
            }
            ty = best.y
            sg = on.count % 2 == 0 ? -way(on[on.count - 1]) : way(on[on.count - 1])
        }
        let yaw = sg * (on.count > 1 ? 0.10 + 0.12 * rng.next() : 0.20 + 0.10 * rng.next())
        let tx = (rng.next() - 0.5) * 0.06
        var top = Self.grate + 0.09
        for l in on where on.count > 1 || abs(l.p[1].y - ty) < 0.12 { top = max(top, max(l.p[1].z, l.p[2].z) + l.left + 0.09) }
        let from = SIMD3(0.10 * sg, -1.55, 0.02)
        var l = Log(seed: number(), yaw: yaw + 0.5 * sg, at: from)
        let time = 0.62 - 0.20 * pw
        let v = SIMD3((tx - from.x) / time, (ty - from.y) / time, (top + 0.05 - from.z + 0.5 * Self.g * time * time) / time)
        let turn = -0.5 * sg / time
        l.spin = (rng.next() - 0.5) * 6 + 5 * sg
        l.roll = -l.spin * time
        l.down = false
        for k in 0..<4 {
            let r = l.p[k] - from
            l.o[k] = l.p[k] - (v + SIMD3(-turn * r.y, turn * r.x, 0)) * Self.h
        }
        logs.append(l)
        return true
    }

    /// What the poker is doing to the embers: swept as far as `to` along x, `heap` of the way raked together, and blown on.
    mutating func rake(to: Double, heap: Double, air: Double) {
        swept = to
        heaped = max(heaped, heap)
        coal = max(coal, 0.030)
        heat = max(heat, min(Self.core, heat + air))
        moving = max(moving, 0.25)
    }

    /// The ash is off.
    mutating func clear() {
        cover = 0
        swept = 9
        ash = min(ash, 0.0008)
    }

    /// Which way off the middle the logs lie.
    var lean: Double { logs.reduce(0) { $0 + $1.p[0].x + $1.p[3].x } }

    /// The log that has burnt the longest.
    var oldest: Double? { logs.filter { $0.down && $0.age < 1 }.max { $0.age < $1.age }?.seed }

    /// Burns the log `seed` through `share` of its life at one go; nil lets them all burn as they will. False once it is ash.
    @discardableResult
    mutating func race(_ seed: Double?, _ share: Double) -> Bool {
        touched = true
        var on = false
        for i in logs.indices {
            let it = logs[i].seed == seed && logs[i].age < 1.05
            // Such a blaze sets light to what lies on it, or the fire would be out once this one is gone.
            let caught = !it && seed != nil && logs[i].down && logs[i].age < 0.09
            logs[i].racing = it || caught
            if caught { logs[i].age += share * 0.10 }
            guard it else { continue }
            logs[i].age += share
            coal = min(0.075, coal + share * 0.014)
            heat = min(1, heat + share)
            moving = max(moving, 0.25)
            on = logs[i].age < 1.05
        }
        return on
    }

    /// A shove from the poker: every log moves at `v` metres a second and turns, the one it touches (by its seed) the most.
    mutating func shove(_ first: Double?, _ v: SIMD3<Double>, turn: Double) {
        touched = true
        for i in logs.indices where logs[i].down {
            let s = first == nil || logs[i].seed == first ? 1.0 : 0.35
            for k in 0..<4 { logs[i].o[k] = logs[i].p[k] - v * s * Self.h }
            logs[i].spin += turn * s
        }
        moving = max(moving, 1.2)
        rest = 0
    }

    /// Whether `l` is on the move just now, however little.
    static func stirs(_ l: Log) -> Bool { l.racing || flies(l) }
    static func flies(_ l: Log) -> Bool {
        !l.down || abs(l.spin) > 0.05 || zip(l.p, l.o).contains { length_squared($0 - $1) > 4e-7 }
    }

    /// How long ago a spot of a log caught, as a share of the log's life; below zero, it has yet to. The same as sinceAt in
    /// pile.glsl, for wood that is slow to catch. `u` is how far along it from the middle, `under` 1 below and -1 on top.
    static func since(_ l: Log, _ u: Double, _ under: Double) -> Double {
        let x = (u - 0.05 * sin(l.seed * 40)) / 0.45
        return l.age - (0.002 + (0.006 + 0.15 * x * x + 0.030 * (1 - under)) * (0.15 + 1.7 * 0.72))
    }

    /// Moves on by a sixtieth of a second of falling and `dt` seconds of burning.
    mutating func step(_ dt: Double) {
        // A new log takes its time to catch: longer over embers alone, longest with ash on them.
        let flames = logs.reduce(0) { $0 + ($1.down ? ease(0.02, 0.10, $1.age) * (1 - ease(0.60, 0.95, $1.age)) : 0) }
        let warmth = min(1, 0.16 + 0.44 * heat * (1 - 0.75 * cover) + 0.40 * min(1, flames))
        for i in logs.indices where logs[i].down { logs[i].age += dt / Self.life * (warmth + (1 - warmth) * ease(0.015, 0.06, logs[i].age)) }
        let alight = logs.reduce(0) { $0 + ease(0, 0.06, $1.age) * (1 - ease(0.75, 1, $1.age)) }
        let falling = logs.reduce(0) { $0 + ease(0.15, 0.45, $1.age) * (1 - ease(0.95, 1.05, $1.age)) }
        coal = min(0.075, coal + dt * (falling * 0.052 / Self.life * 1.4 - coal * 0.65 / Self.life))
        ash = min(0.030, ash + dt * coal * 0.10 / Self.life)
        let want = min(1, 0.55 * alight + 0.45 * min(1, falling) + 0.25 * min(1, alight))
        heat += (want - heat) * (1 - exp(-dt / (want > heat ? 40 : 900)))
        logs.removeAll { $0.age >= 1.05 }
        if isOut {
            cover = min(1, cover + dt / 240)
        } else {
            cover = max(0, cover - dt / 90)
            heaped = max(0, heaped - dt / 1500)
        }
        for i in logs.indices where !logs[i].broke && logs[i].age > logs[i].breaksAt {
            logs[i].broke = true
            logs[i].brokeAt = logs[i].age
            events.append(Event(broke: true, at: logs[i].p[1], strength: 1))
            moving = 1
            rest = 0
            logs[i].o[1].z += 0.004
            logs[i].o[2].z += 0.004
        }
        moving = max(0, moving - Self.h)
        rest += Self.h
        settle()
    }

    private static func ends(_ l: Log) -> [(Int, Int)] { l.broke ? [(0, 1), (2, 3)] : [(0, 3)] }

    private mutating func settle() {
        let h = Self.h
        let bed = 0.02 + coal * 0.8
        let fall = SIMD3(0, 0, Self.g * h * h)
        for i in logs.indices {
            let damp = logs[i].down ? 0.94 : 1.0
            for k in 0..<4 {
                let v = logs[i].p[k] - logs[i].o[k]
                logs[i].o[k] = logs[i].p[k]
                logs[i].p[k] += v * damp - fall
            }
            if logs[i].down { logs[i].spin *= 0.90 }
            logs[i].roll += logs[i].spin * h
        }
        for _ in 0..<8 {
            for i in logs.indices {
                let q = logs[i].share, long = 2 * logs[i].half
                if !logs[i].broke {
                    keep(i, 0, 3, long)
                    let m = logs[i].p[0] + (logs[i].p[3] - logs[i].p[0]) * q
                    logs[i].p[1] = m
                    logs[i].p[2] = m
                } else {
                    keep(i, 0, 1, long * q)
                    keep(i, 2, 3, long * (1 - q))
                }
            }
            for i in logs.indices {
                for e in Self.ends(logs[i]) { floor(i, e, bed) }
                for j in logs.indices where j > i {
                    for e in Self.ends(logs[i]) { for f in Self.ends(logs[j]) { touch(i, e, j, f) } }
                }
            }
        }
        for i in logs.indices {
            // The basket's ends keep a log from sliding out sideways.
            let x = 0.5 * (logs[i].p[0].x + logs[i].p[3].x)
            let over = x - min(0.07, max(-0.07, x))
            if logs[i].down, over != 0 { for k in 0..<4 { logs[i].p[k].x -= over * 0.35; logs[i].o[k].x -= over * 0.35 } }
            if !logs[i].broke {
                let q = logs[i].share
                for k in 1...2 {
                    logs[i].p[k] = logs[i].p[0] + (logs[i].p[3] - logs[i].p[0]) * q
                    logs[i].o[k] = logs[i].o[0] + (logs[i].o[3] - logs[i].o[0]) * q
                }
            }
            guard logs[i].down else { moving = max(moving, 0.5); continue }
            // Bark grips: a slow creep is no movement at all, and after a moment nothing rocks any more.
            let grip = 0.035 + 0.30 * ease(1.5, 4.0, rest)
            for k in 0..<4 {
                let d = logs[i].p[k] - logs[i].o[k]
                let speed = length(d) / h
                if speed < grip {
                    logs[i].o[k] = logs[i].p[k]
                } else {
                    logs[i].o[k].x = logs[i].p[k].x - d.x * 0.80
                    logs[i].o[k].y = logs[i].p[k].y - d.y * 0.80
                }
                if speed > max(0.10, grip) { moving = max(moving, 0.25) }
            }
        }
    }

    private mutating func keep(_ i: Int, _ a: Int, _ b: Int, _ long: Double) {
        let d = logs[i].p[b] - logs[i].p[a]
        let n = max(1e-6, length(d))
        let k = 0.5 * (n - long) / n
        logs[i].p[a] += d * k
        logs[i].p[b] -= d * k
    }

    private mutating func land(_ i: Int, _ at: SIMD3<Double>) {
        guard !logs[i].down else { return }
        let speed = length(logs[i].p[1] - logs[i].o[1]) / Self.h
        logs[i].down = true
        logs[i].spin *= 0.35
        events.append(Event(broke: false, at: at, strength: min(1, speed / 5)))
        moving = 1.2
        rest = 0
        // Its weight goes into the pile, not back up.
        for k in 0..<4 { logs[i].o[k] = logs[i].p[k] - (logs[i].p[k] - logs[i].o[k]) * SIMD3(0.30, 0.30, 0.35) }
    }

    private mutating func floor(_ i: Int, _ ends: (Int, Int), _ bed: Double) {
        let r = logs[i].left * 0.95
        for k in [ends.0, ends.1] {
            let p = logs[i].p[k]
            let on = abs(p.x) < 0.47 && p.y > -0.22 && p.y < 0.28
            var gone = ease(0.86, 1, logs[i].age)
            // Burnt through, the inner ends drop between the bars and sink into the coals.
            if logs[i].broke, k == 1 || k == 2 { gone = max(gone, 0.38 + 0.50 * ease(0, 0.16, logs[i].age - logs[i].brokeAt)) }
            let z = (on ? Self.grate * (1 - gone) + bed * gone : (abs(p.y) > 0.3 ? 0 : Self.grate)) + r
            if p.z < z, p.y > -0.45 {
                land(i, p)
                logs[i].p[k].z = z
            }
            if logs[i].down, r < 0.235, p.y - r < -0.235 { logs[i].p[k].y = -0.235 + r }
            if logs[i].p[k].y + r > 0.262 { logs[i].p[k].y = 0.262 - r }
        }
    }

    private mutating func touch(_ i: Int, _ e: (Int, Int), _ j: Int, _ f: (Int, Int)) {
        let a = logs[i].p[e.0], b = logs[i].p[e.1], c = logs[j].p[f.0], d = logs[j].p[f.1]
        let u = b - a, v = d - c, r = a - c
        let uu = max(1e-9, dot(u, u)), vv = max(1e-9, dot(v, v)), vr = dot(v, r), uv = dot(u, v), ur = dot(u, r)
        let den = uu * vv - uv * uv
        let s0 = den > 1e-9 ? min(1, max(0, (uv * vr - ur * vv) / den)) : 0.5
        let t = min(1, max(0, (uv * s0 + vr) / vv))
        press(i, e, j, f, min(1, max(0, (uv * t - ur) / uu)), t)
        // Nearly side by side, they touch along their length: press at both ends of it as well.
        for s in [0.12, 0.88] {
            let a = logs[i].p[e.0], b = logs[i].p[e.1], c = logs[j].p[f.0], v = logs[j].p[f.1] - c
            press(i, e, j, f, s, min(1, max(0, dot(a + (b - a) * s - c, v) / max(1e-9, dot(v, v)))))
        }
    }

    private mutating func press(_ i: Int, _ e: (Int, Int), _ j: Int, _ f: (Int, Int), _ s: Double, _ t: Double) {
        let a = logs[i].p[e.0], b = logs[i].p[e.1], c = logs[j].p[f.0], d = logs[j].p[f.1]
        let g = a + (b - a) * s - c - (d - c) * t
        let n = length(g)
        let reach = (logs[i].left + logs[j].left) * 0.97
        guard n < reach, n >= 1e-6 else { return }
        for x in [i, j] where !logs[x].down { land(x, a + (b - a) * s) }
        let k = (reach - n) / n / ((1 - s) * (1 - s) + s * s + (1 - t) * (1 - t) + t * t)
        // The one underneath is held down by the weight on it: it hardly slides.
        let up = min(1, max(-1, g.z / n * 2))
        let lo = 1 - 0.94 * max(0, -up), hi = 1 - 0.94 * max(0, up)
        let x = g * k * SIMD3(lo, lo, 1), y = g * k * SIMD3(hi, hi, 1)
        logs[i].p[e.0] += x * (1 - s)
        logs[i].p[e.1] += x * s
        logs[j].p[f.0] -= y * (1 - t)
        logs[j].p[f.1] -= y * t
    }

    /// The numbers the shaders read (the Pile block in pile.glsl). `steps` is how finely to look; `fine` how fine
    /// the pictures are to be read. While a new fire is catching, its log is burnt only as far as `age`, and the coals are at
    /// `warm` of their heat.
    func fill(steps: Float, fine: SIMD4<Float>, brand: Bool, age: Double? = nil, warm: Double = 1) -> [SIMD4<Float>] {
        var out = [SIMD4<Float>](repeating: .zero, count: Self.numbers)
        var n = 0
        func piece(_ l: Log, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ from: Double, _ to: Double, _ broken: Float) {
            let r = l.left
            guard n < Self.pieces, r > 0.002 else { return }
            out[n] = SIMD4(Float(a.x), Float(a.y), Float(a.z), Float(r))
            out[Self.pieces + n] = SIMD4(Float(b.x), Float(b.y), Float(b.z), Float(l.r0))
            out[Self.pieces * 2 + n] = SIMD4(Float(from), Float(to), Float(min(1, l.age)), Float(l.seed))
            out[Self.pieces * 3 + n] = SIMD4(Float(cos(l.roll)), Float(sin(l.roll)), Float(l.hot), broken)
            n += 1
        }
        // Newest first: should there ever be more pieces than places, it is the dust of the oldest that goes.
        for var l in logs.reversed() {
            if let age { l.age = min(l.age, age) }
            if l.broke {
                piece(l, l.p[0], l.p[1], -l.half, l.cut, 2)
                piece(l, l.p[2], l.p[3], l.cut, l.half, 1)
            } else {
                piece(l, l.p[0], l.p[3], -l.half, l.half, 0)
            }
        }
        out[Self.pieces * 4] = SIMD4(Float(coal), Float(ash), Float(heat * warm), steps)
        out[Self.pieces * 4 + 1] = fine
        out[Self.pieces * 4 + 2] = SIMD4(brand ? 1 : 0, Float(cover), Float(heaped), Float(swept))
        return out
    }

    /// Where a point of the hearth is in the picture, in the shaders' metres (x across, y up).
    static func seen(_ p: SIMD3<Double>) -> SIMD2<Double> {
        // The same eye as in room.frag: at (0, -2.62, 0.70), looking at (0, 0, 0.33).
        let n = (2.62 * 2.62 + 0.37 * 0.37).squareRoot()
        let fy = 2.62 / n, fz = -0.37 / n
        let dy = p.y + 2.62, dz = p.z - 0.70
        let far = dy * fy + dz * fz
        let sx = p.x / far / 0.290323, sy = (dz * fy - dy * fz) / far / 0.163306
        return SIMD2(-0.76819 + (sx * 0.5 + 0.5) * 1.5364, -0.1167 + (sy * 0.5 + 0.5) * 0.8733)
    }
}
