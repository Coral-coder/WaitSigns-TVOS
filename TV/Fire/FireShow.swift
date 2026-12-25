import Foundation

/// The sounds the fire can make.
enum Noise: String, CaseIterable { case tick, pop, snap, land, `break` }

/// A sound to be heard `wait` real seconds after the picture being drawn now.
struct Cue {
    let noise: Noise
    let strength: Float
    let side: Float
    let wait: Double
}

/// One pop in the wood: it throws the sparks, puffs the flame, flashes on the bricks and makes one crackle.
struct Pop {
    let id: Int
    let due: Double
    let at: SIMD2<Float>
    let strength: Float
    let num: Float
    let sheet: Float
    let v: SIMD2<Float>
}

/// The fire from one moment to the next: its clock, its logs, and every pop. Pops are decided a little ahead of
/// when they happen, so their sound can set off early enough to be heard as they are seen. The Android app's
/// FireShow.kt is the same.
struct FireShow {
    static let step = 1.0 / 60
    /// The most pops that show at once.
    static let most = 12

    private var rng: Chance
    private(set) var pile: Pile
    /// Seconds of the fire's own time. At half speed it runs at half the clock on the wall.
    private(set) var time = 0.0
    /// Pops that have happened, newest first.
    private(set) var pops: [Pop] = []
    /// Pops still to come, soonest first.
    private var coming: [Pop] = []
    private var heard: Set<Int> = []
    /// Sounds decided since they were last taken.
    var cues: [Cue] = []
    /// How far ahead pops are decided, in real seconds; at least as long as the sound takes to come out.
    var lead = 0.30
    private var nextPop = 0.4
    private var owed = 0.0
    private var told: Set<Double> = []
    private var count = 0

    init(seed: UInt64) {
        rng = Chance(seed ^ 0x5DEECE66D)
        pile = Pile(seed: seed)
    }

    /// Moves the fire on by `real` seconds on the wall.
    mutating func advance(_ real: Double, speed: Double) {
        let dt = real * speed
        time += dt
        owed += dt
        while owed >= Self.step {
            owed -= Self.step
            pile.step(Self.step)
            let events = pile.events
            pile.events.removeAll()
            for e in events { felt(e) }
        }
        plan(speed)
        while let p = coming.first, p.due <= time { pops.insert(p, at: 0); coming.removeFirst() }
        while pops.count > Self.most {
            // The faintest of the older ones makes room.
            var at = pops.count - 1
            for i in stride(from: pops.count - 1, through: 3, by: -1) where pops[i].strength < pops[at].strength { at = i }
            pops.remove(at: at)
        }
        let now = time
        pops.removeAll { now - $0.due > 0.8 + 2.0 * Double($0.strength) }
    }

    /// Throws a log on. False when there are three already.
    mutating func toss(_ power: Double, speed: Double) -> Bool {
        guard pile.toss(power) else { return false }
        // Where it will land is already settled, so its thud can be set off ahead of time.
        var ahead = pile
        for i in 1...150 {
            ahead.step(Self.step)
            let e = ahead.events.first { !$0.broke }
            ahead.events.removeAll()
            if let e {
                cues.append(Cue(noise: .land, strength: Float(0.45 + 0.55 * e.strength), side: Float(e.at.x), wait: (Double(i) * Self.step - owed) / speed))
                break
            }
        }
        return true
    }

    /// Wood landing or breaking: embers and sparks fly, and it goes on crackling for a moment.
    private mutating func felt(_ e: Pile.Event) {
        let n = e.broke ? 5 : 4 + Int(5 * e.strength)
        add(due: time, at: e.at, strength: 0.75 + 0.25 * e.strength, v: SIMD2(0, 1.5))
        for _ in 0..<n {
            let x = e.at.x + (rng.next() - 0.5) * 0.45
            let due = time + lead + 0.02 + 0.9 * pow(rng.next(), 1.6)
            decide(due, SIMD3(x, e.at.y - 0.05, e.at.z), 0.15 + 0.5 * rng.next() * e.strength, up: 1)
        }
    }

    private mutating func plan(_ speed: Double) {
        let horizon = time + lead * speed
        for l in pile.logs where !l.broke && l.age > l.breaksAt - lead * speed / Pile.life && !told.contains(l.seed) {
            told.insert(l.seed)
            cues.append(Cue(noise: .break, strength: 1, side: Float(l.p[1].x), wait: max(0, (l.breaksAt - l.age) * Pile.life / speed)))
        }
        if told.count > 8 { told.formIntersection(pile.logs.map(\.seed)) }
        while nextPop < horizon {
            burst(max(nextPop, time))
            nextPop = max(nextPop, time) - log(1 - rng.next()) / rate
        }
        // Anything decided on landing or breaking still has to be heard.
        for p in coming where p.due < horizon && !heard.contains(p.id) {
            heard.insert(p.id)
            let noise: Noise = p.strength < 0.20 ? .tick : (p.strength < 0.58 ? .pop : .snap)
            cues.append(Cue(noise: noise, strength: p.strength, side: p.at.x, wait: max(0, (p.due - time) / speed)))
        }
        if heard.count > 200 { heard.formIntersection(coming.map(\.id)) }
    }

    /// Pops a second: green wood and more logs crackle more, coals only tick.
    var rate: Double {
        0.30 + pile.logs.reduce(0) { sum, l in
            sum + (l.down ? 1.5 * ease(0, 0.03, l.age) * (1 + 0.5 * (1 - ease(0.05, 0.30, l.age))) * (1 - 0.85 * ease(0.70, 1, l.age)) : 0)
        }
    }

    private mutating func burst(_ at: Double) {
        let s = 0.03 + 0.97 * pow(rng.next(), 9)
        let alight = pile.logs.filter { $0.down && $0.age > 0.004 && $0.age < 1 }
        var pick = rng.next() * (alight.reduce(0) { $0 + $1.hot * (1 - 0.7 * $1.age) } + 0.15)
        guard let l = alight.first(where: { pick -= $0.hot * (1 - 0.7 * $0.age); return pick <= 0 }) else {
            // Down in the coals.
            decide(at, SIMD3((rng.next() - 0.5) * 0.46, -0.04 - 0.08 * rng.next(), 0.03 + pile.coal), s * 0.6, up: 0.6)
            return
        }
        // Somewhere it is burning, on the side that shows.
        let reach = 0.10 + 0.30 * ease(0, 0.30, l.age)
        let u = min(l.half * 0.95, max(-l.half * 0.95, (rng.next() - 0.5) * 2 * reach))
        let first = u < l.cut
        let a = !l.broke || first ? l.p[0] : l.p[2], b = !l.broke || !first ? l.p[3] : l.p[1]
        let from = !l.broke || first ? -l.half : l.cut, to = !l.broke || !first ? l.half : l.cut
        let on = a + (b - a) * ((u - from) / (to - from))
        let turn = -0.35 + 1.9 * rng.next()
        let r = l.left * 0.96
        decide(at, on + SIMD3(0, -cos(turn) * r, sin(turn) * r), s, up: 0.4 + 0.8 * sin(turn))
        // A good crack often sets off a few small ones.
        if s > 0.3, rng.next() < 0.6 {
            var t = at
            for _ in 0...Int(3 * rng.next()) {
                t += 0.04 + 0.12 * rng.next()
                decide(t, SIMD3(on.x + 0.05 * (rng.next() - 0.5), a.y - r, on.z), 0.05 + 0.12 * rng.next(), up: 0.6)
            }
        }
    }

    private mutating func decide(_ due: Double, _ at: SIMD3<Double>, _ s: Double, up: Double) {
        let vx = (rng.next() - 0.5) * 1.1, vz = up * (0.6 + 0.7 * rng.next())
        add(due: due, at: at, strength: min(1, s), v: SIMD2(Float(vx), Float(vz)))
    }

    private mutating func add(due: Double, at: SIMD3<Double>, strength: Double, v: SIMD2<Float>) {
        let m = Pile.seen(at)
        count += 1
        // The sheet of flame nearest in front of it: 0 at the back, 2 at the front.
        let p = Pop(id: count, due: due, at: SIMD2(Float(m.x), Float(m.y)), strength: Float(strength), num: Float(rng.next() * 97),
                    sheet: at.y < -0.10 ? 2 : (at.y < 0.08 ? 1 : 0), v: v)
        if due <= time { pops.insert(p, at: 0); return }
        var i = coming.count
        while i > 0, coming[i - 1].due > due { i -= 1 }
        coming.insert(p, at: i)
    }

    /// The numbers the shaders read (the Pops block in pops.glsl), and how many pops there are.
    func fill() -> (numbers: [SIMD4<Float>], count: Int) {
        var out = [SIMD4<Float>](repeating: .zero, count: Self.most * 2)
        let n = min(Self.most, pops.count)
        for i in 0..<n {
            let p = pops[i]
            out[i] = SIMD4(p.at.x, p.at.y, Float(time - p.due), p.strength)
            out[Self.most + i] = SIMD4(p.num, p.sheet, p.v.x, p.v.y)
        }
        return (out, n)
    }
}
