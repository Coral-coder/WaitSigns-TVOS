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
/// when they happen, so their sound can set off early enough to be heard as they are seen.
struct FireShow {
    static let step = 1.0 / 60
    /// The most pops that show at once.
    static let most = 12
    /// How many fours of numbers the shaders are sent: two for each pop, and two for the poker.
    static let numbers = most * 2 + 2

    private var rng: Chance
    private(set) var pile: Pile
    /// Seconds of the fire's own time. At half speed it runs at half the clock on the wall.
    private(set) var time = 0.0
    /// Its log has yet to be dropped on and to catch.
    var isUnlit: Bool { time == 0 }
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

    /// Which fire this is: no two are the same one.
    let born = UInt64.random(in: 1...UInt64.max)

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
        work()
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

    // MARK: The poker

    private enum Deed { case poke(Double), settle, rake }
    private struct Stroke {
        let deed: Deed
        /// The log it goes to, by its seed, and where it touches.
        let on: Double?
        let touch: SIMD3<Double>
        let began: Double
        var done = 0
        var next = 0.0
    }
    private var stroke: Stroke?
    /// The poker's tip, and the hand that holds it.
    private var tip = SIMD3<Double>.zero, hand = SIMD3<Double>.zero

    /// Pokes the logs along, to the left (-1) or to the right (1). False when there is none, or the poker is busy.
    @discardableResult
    mutating func poke(_ way: Double) -> Bool {
        guard stroke == nil, let l = pile.logs.filter({ $0.down && $0.age < 1 }).min(by: { $0.p[1].y + $0.p[2].y < $1.p[1].y + $1.p[2].y }) else { return false }
        // On the face of the one in front, on the side it is pushed from.
        let a = way > 0 || !l.broke ? l.p[0] : l.p[2], b = way < 0 || !l.broke ? l.p[3] : l.p[1]
        stroke = Stroke(deed: .poke(way), on: l.seed, touch: a + (b - a) * (0.5 - way * 0.20) + SIMD3(0, -0.86, 0.40) * l.left, began: time)
        return true
    }

    /// Settles the logs. When they have all burnt away it sweeps the ash off the embers and rakes them together instead.
    @discardableResult
    mutating func settle() -> Bool {
        guard stroke == nil else { return false }
        if let l = pile.logs.filter({ $0.down && $0.age < 1 }).max(by: { $0.p[1].z < $1.p[1].z }) {
            let a = l.broke ? l.p[2] : l.p[0]
            stroke = Stroke(deed: .settle, on: l.seed, touch: a + (l.p[3] - a) * 0.62 + SIMD3(0, -0.55, 0.84) * l.left, began: time)
            return true
        }
        guard pile.isOut else { return false }
        stroke = Stroke(deed: .rake, on: nil, touch: SIMD3(0, -0.05, 0.05), began: time)
        return true
    }

    private mutating func work() {
        guard var s = stroke else { return }
        defer { if stroke != nil { stroke = s } }
        let t = time - s.began, c = s.touch
        var side = 1.0
        if case .poke(let way) = s.deed { side = -way }
        // Held from below and to one side, out of the picture; it comes in along its own length.
        func reach(_ k: Double, _ to: SIMD3<Double>) {
            let h = SIMD3(side * 0.62, -1.62, 0.13), out = 1 - k
            tip = to + (h - to) * out
            hand = h + (h - to) * out * 0.9
            hand.x += (to.x - c.x) * 0.3
        }
        switch s.deed {
        case .poke(let way):
            let push = ease(0.30, 0.55, t)
            reach(ease(0, 0.30, t) * (1 - ease(0.66, 1.05, t)), c + SIMD3(way * 0.045, 0.012, 0) * push)
            if t > 0.30, s.done == 0 {
                s.done = 1
                pile.shove(s.on, SIMD3(way * 0.75, 0.10, 0.22), turn: way * 1.5)
                stir(c.x, 9)
            }
            if t > 1.05 { stroke = nil }
        case .settle:
            let lift = ease(0.32, 0.46, t) * (1 - ease(0.46, 0.60, t))
            reach(ease(0, 0.32, t) * (1 - ease(0.72, 1.12, t)), c + SIMD3(0, 0, 0.018 * lift - 0.020 * ease(0.46, 0.60, t)))
            if t > 0.34, s.done == 0 {
                s.done = 1
                // Up a little and down again, back towards the middle.
                let on = pile.logs.filter(\.down)
                let mid = on.reduce(0) { $0 + 0.5 * ($1.p[0].x + $1.p[3].x) } / Double(max(1, on.count))
                pile.shove(nil, SIMD3(-mid * 3, 0, 0.62), turn: 1.2)
            }
            if t > 0.50, s.done == 1 { s.done = 2; stir(c.x, 12) }
            if t > 1.12 { stroke = nil }
        case .rake:
            // Across and back to clear the ash, then in from each side to heap the embers.
            let there = 0.31 - 0.62 * ease(0.40, 1.15, t) + 0.62 * ease(1.25, 1.95, t)
            let x = there - 0.25 * ease(2.05, 2.70, t) - 0.37 * ease(2.78, 3.05, t) + 0.25 * ease(3.10, 3.75, t)
            let y = -0.115 + 0.055 * ease(1.15, 1.30, t) + 0.03 * ease(1.95, 2.05, t)
            let z = 0.034 + pile.coal * 0.5 + 0.05 * ease(2.70, 2.86, t) * (1 - ease(2.94, 3.10, t))
            reach(ease(0, 0.40, t) * (1 - ease(3.80, 4.25, t)), SIMD3(x, y, z))
            pile.rake(to: t < 0.40 ? 9 : (t < 1.15 ? x : -9), heap: 0.5 * ease(2.05, 2.70, t) + 0.5 * ease(3.10, 3.75, t), air: 0.006)
            if t > 0.45, t < 3.70, t > s.next {
                s.next = t + 0.10 + 0.16 * rng.next()
                decide(time + lead + 0.02, SIMD3(x, y, z + 0.02), 0.08 + 0.30 * rng.next(), up: 0.8)
            }
            if t > 4.25 { pile.clear(); stroke = nil }
        }
    }

    /// Wood shifted by the poker: a burst of crackles and sparks from where it is alight.
    private mutating func stir(_ x: Double, _ n: Int) {
        for i in 0..<n {
            guard let on = alight(x) else { return }
            let due = time + lead + 0.02 + 0.75 * pow(rng.next(), 1.5)
            decide(due, on.at, i < 2 ? 0.45 + 0.40 * rng.next() : 0.05 + 0.40 * rng.next(), up: 1)
        }
    }

    // MARK: Pops

    /// Somewhere that is burning, on a log or down in the coals: the nearest to `x` of a few.
    private mutating func alight(_ x: Double) -> (at: SIMD3<Double>, up: Double)? {
        var best: (at: SIMD3<Double>, up: Double)?
        for l in pile.logs {
            for _ in 0..<3 {
                guard let p = spot(l) else { continue }
                if best == nil || abs(p.at.x - x) < abs(best!.at.x - x) { best = p }
            }
        }
        if best != nil { return best }
        guard pile.heat > 0.25 else { return nil }
        return (SIMD3(min(0.22, max(-0.22, x + (rng.next() - 0.5) * 0.3)), -0.06, 0.03 + pile.coal), 0.6)
    }

    /// Somewhere `l` has caught, on the side that shows: where it is, and how far up it faces. Nothing if it has yet to.
    private mutating func spot(_ l: Log) -> (at: SIMD3<Double>, up: Double)? {
        guard l.down, l.age < 1 else { return nil }
        for _ in 0..<6 {
            let u = (rng.next() * 2 - 1) * l.half * 0.94, turn = -0.75 + 2.3 * rng.next()
            guard Pile.since(l, u, -sin(turn)) > 0.006 else { continue }
            let first = u < l.cut
            let a = !l.broke || first ? l.p[0] : l.p[2], b = !l.broke || !first ? l.p[3] : l.p[1]
            let from = !l.broke || first ? -l.half : l.cut, to = !l.broke || !first ? l.half : l.cut
            let on = a + (b - a) * ((u - from) / (to - from)), r = l.left * 0.96
            return (on + SIMD3(0, -cos(turn) * r, sin(turn) * r), 0.4 + 0.8 * max(0, sin(turn)))
        }
        return nil
    }

    /// How much of `l` has caught, 0...1.
    private static func caught(_ l: Log) -> Double {
        guard l.down, l.age < 1 else { return 0 }
        var n = 0
        for i in 0..<9 { for under in [0.6, -0.5] where Pile.since(l, Double(i - 4) / 4.4 * l.half, under) > 0.006 { n += 1 } }
        return Double(n) / 18
    }

    /// Wood landing or breaking: embers and sparks fly, and it goes on crackling for a moment.
    private mutating func felt(_ e: Pile.Event) {
        let n = e.broke ? 5 : 4 + Int(5 * e.strength)
        // The sparks come out of what was burning already, not out of the wood that has just come.
        guard let hit = alight(e.at.x) else { return }
        add(due: time, at: hit.at, strength: 0.75 + 0.25 * e.strength, v: SIMD2(0, 1.5))
        for _ in 0..<n {
            guard let on = alight(e.at.x + (rng.next() - 0.5) * 0.45) else { return }
            let due = time + lead + 0.02 + 0.9 * pow(rng.next(), 1.6)
            decide(due, on.at, 0.15 + 0.5 * rng.next() * e.strength, up: 1)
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

    /// Pops a second: the more of the wood is burning the more it crackles, green wood most; coals only tick.
    var rate: Double {
        0.30 + pile.logs.reduce(0) { sum, l in
            sum + 2.6 * min(1, Self.caught(l) * 1.6) * (1 + 0.5 * (1 - ease(0.05, 0.30, l.age))) * (1 - 0.85 * ease(0.70, 1, l.age))
        }
    }

    private mutating func burst(_ at: Double) {
        let s = 0.03 + 0.97 * pow(rng.next(), 8)
        let shares = pile.logs.map { Self.caught($0) * (1 - 0.7 * $0.age) }
        var pick = rng.next() * (shares.reduce(0, +) + 0.10)
        guard let k = shares.firstIndex(where: { pick -= $0; return pick <= 0 }) else {
            // Down in the coals.
            if pile.heat > 0.2, pile.cover < 0.5 { decide(at, SIMD3((rng.next() - 0.5) * 0.46, -0.04 - 0.08 * rng.next(), 0.03 + pile.coal), s * 0.6, up: 0.6) }
            return
        }
        // Somewhere it is burning, on the side that shows.
        guard let on = spot(pile.logs[k]) else { return }
        decide(at, on.at, s, up: on.up)
        // A good crack often sets off a few small ones.
        if s > 0.3, rng.next() < 0.6 {
            var t = at
            for _ in 0...Int(3 * rng.next()) {
                t += 0.04 + 0.12 * rng.next()
                decide(t, on.at + SIMD3(0.03 * (rng.next() - 0.5), 0, 0), 0.05 + 0.12 * rng.next(), up: 0.6)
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
        var out = [SIMD4<Float>](repeating: .zero, count: Self.numbers)
        let n = min(Self.most, pops.count)
        for i in 0..<n {
            let p = pops[i]
            out[i] = SIMD4(p.at.x, p.at.y, Float(time - p.due), p.strength)
            out[Self.most + i] = SIMD4(p.num, p.sheet, p.v.x, p.v.y)
        }
        if stroke != nil {
            out[Self.most * 2] = SIMD4(Float(tip.x), Float(tip.y), Float(tip.z), 1)
            out[Self.most * 2 + 1] = SIMD4(Float(hand.x), Float(hand.y), Float(hand.z), 0)
        }
        return (out, n)
    }
}
