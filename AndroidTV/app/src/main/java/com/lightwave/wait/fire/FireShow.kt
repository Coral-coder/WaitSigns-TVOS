package com.lightwave.wait.fire

import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

/** The sounds the fire can make. */
enum class Noise { TICK, POP, SNAP, LAND, BREAK }

/** A sound to be heard [wait] real seconds after the picture being drawn now. */
class Cue(val noise: Noise, val strength: Float, val side: Float, val wait: Double)

/** One pop in the wood: it throws the sparks, puffs the flame, flashes on the bricks and makes one crackle. */
class Pop(
    val due: Double, val x: Float, val z: Float, val strength: Float, val num: Float,
    val sheet: Float, val vx: Float, val vz: Float,
)

/**
 * The fire from one moment to the next: its clock, its logs, and every pop. Pops are decided a little ahead
 * of when they happen, so their sound can set off early enough to be heard as they are seen.
 */
class FireShow(seed: Long) {
    private val rng = Random(seed)
    val pile = Pile(seed)
    /** Seconds of the fire's own time. At half speed it runs at half the clock on the wall. */
    var time = 0.0
        private set
    /** Pops that have happened, newest first. */
    val pops = ArrayList<Pop>()
    /** Pops still to come, soonest first. */
    private val coming = ArrayList<Pop>()
    /** Sounds decided since they were last taken. */
    val cues = ArrayList<Cue>()
    /** How far ahead pops are decided, in real seconds; at least as long as the sound takes to come out. */
    var lead = 0.30
    private var nextPop = 0.4
    private var owed = 0.0
    private val told = HashSet<Log>()

    /** Moves the fire on by [real] seconds on the wall. */
    fun advance(real: Double, speed: Double) {
        val dt = real * speed
        time += dt
        owed += dt
        while (owed >= STEP) {
            owed -= STEP
            pile.step(STEP)
            for (e in pile.events) felt(e)
            pile.events.clear()
        }
        plan(speed)
        while (coming.isNotEmpty() && coming[0].due <= time) pops.add(0, coming.removeAt(0))
        while (pops.size > MOST) {
            // The faintest of the older ones makes room.
            var at = pops.size - 1
            for (i in pops.size - 1 downTo 3) if (pops[i].strength < pops[at].strength) at = i
            pops.removeAt(at)
        }
        pops.removeAll { time - it.due > 0.8 + 2.0 * it.strength }
    }

    /** Throws a log on. False when there are three already. */
    fun toss(power: Double, speed: Double): Boolean {
        if (!pile.toss(power)) return false
        // Where it will land is already settled, so its thud can be set off ahead of time.
        val ahead = pile.copy()
        for (i in 1..150) {
            ahead.step(STEP)
            val e = ahead.events.firstOrNull { !it.broke }
            ahead.events.clear()
            if (e != null) {
                cues.add(Cue(Noise.LAND, (0.45 + 0.55 * e.strength).toFloat(), e.x.toFloat(), (i * STEP - owed) / speed))
                break
            }
        }
        return true
    }

    /** Wood landing or breaking: embers and sparks fly, and it goes on crackling for a moment. */
    private fun felt(e: Pile.Event) {
        val n = if (e.broke) 5 else 4 + (5 * e.strength).toInt()
        add(Pop(time, seenX(e.x, e.y, e.z), seenY, (0.75 + 0.25 * e.strength).toFloat(), number(), sheetAt(e.y), 0f, 1.5f))
        for (i in 0 until n) {
            val x = e.x + (rng.nextDouble() - 0.5) * 0.45
            val due = time + lead + 0.02 + 0.9 * rng.nextDouble().pow(1.6)
            decide(due, x, e.y - 0.05, e.z, 0.15 + 0.5 * rng.nextDouble() * e.strength, 1.0)
        }
    }

    private fun plan(speed: Double) {
        val horizon = time + lead * speed
        for (l in pile.logs) if (!l.broke && l.age > l.breaksAt - lead * speed / Pile.LIFE && told.add(l)) {
            cues.add(Cue(Noise.BREAK, 1f, l.p[1][0].toFloat(), maxOf(0.0, (l.breaksAt - l.age) * Pile.LIFE / speed)))
        }
        if (told.size > 8) told.retainAll(pile.logs.toSet())
        while (nextPop < horizon) {
            burst(maxOf(nextPop, time), speed)
            nextPop = maxOf(nextPop, time) - ln(1 - rng.nextDouble()) / rate()
        }
        // Anything decided on landing or breaking still has to be heard.
        for (p in coming) if (p.due < horizon && p !in heard) say(p, speed)
        heard.retainAll(coming.toSet())
    }

    private val heard = HashSet<Pop>()

    private fun say(p: Pop, speed: Double) {
        heard.add(p)
        val s = p.strength
        val noise = if (s < 0.20f) Noise.TICK else if (s < 0.58f) Noise.POP else Noise.SNAP
        cues.add(Cue(noise, s, p.x, maxOf(0.0, (p.due - time) / speed)))
    }

    /** Pops a second: green wood and more logs crackle more, coals only tick. */
    fun rate(): Double = 0.30 + pile.logs.sumOf { l ->
        if (l.down) 1.5 * ease(0.0, 0.03, l.age) * (1 + 0.5 * (1 - ease(0.05, 0.30, l.age))) * (1 - 0.85 * ease(0.70, 1.0, l.age)) else 0.0
    }

    private fun burst(at: Double, speed: Double) {
        val s = 0.03 + 0.97 * rng.nextDouble().pow(9.0)
        val alight = pile.logs.filter { it.down && it.age > 0.004 && it.age < 1 }
        val total = alight.sumOf { it.hot * (1 - 0.7 * it.age) }
        var pick = rng.nextDouble() * (total + 0.15)
        val log = alight.firstOrNull { pick -= it.hot * (1 - 0.7 * it.age); pick <= 0 }
        if (log == null) {
            // Down in the coals.
            decide(at, (rng.nextDouble() - 0.5) * 0.46, -0.04 - 0.08 * rng.nextDouble(), 0.03 + pile.coal, s * 0.6, 0.6)
            return
        }
        // Somewhere it is burning, on the side that shows.
        val reach = 0.10 + 0.30 * ease(0.0, 0.30, log.age)
        val u = ((rng.nextDouble() - 0.5) * 2 * reach).coerceIn(-log.half * 0.95, log.half * 0.95)
        val first = u < log.cut
        val a = if (!log.broke) log.p[0] else if (first) log.p[0] else log.p[2]
        val b = if (!log.broke) log.p[3] else if (first) log.p[1] else log.p[3]
        val from = if (!log.broke || first) -log.half else log.cut
        val to = if (!log.broke || !first) log.half else log.cut
        val q = (u - from) / (to - from)
        val turn = -0.35 + 1.9 * rng.nextDouble()
        val r = log.left * 0.96
        decide(at, a[0] + (b[0] - a[0]) * q, a[1] + (b[1] - a[1]) * q - cos(turn) * r, a[2] + (b[2] - a[2]) * q + sin(turn) * r, s, 0.4 + 0.8 * sin(turn))
        // A good crack often sets off a few small ones.
        if (s > 0.3 && rng.nextDouble() < 0.6) {
            var t = at
            for (i in 0..(3 * rng.nextDouble()).toInt()) {
                t += 0.04 + 0.12 * rng.nextDouble()
                decide(t, a[0] + (b[0] - a[0]) * q + 0.05 * (rng.nextDouble() - 0.5), a[1] - r, a[2] + (b[2] - a[2]) * q, 0.05 + 0.12 * rng.nextDouble(), 0.6)
            }
        }
    }

    private fun decide(due: Double, x: Double, y: Double, z: Double, s: Double, up: Double) {
        add(Pop(due, seenX(x, y, z), seenY, min(1.0, s).toFloat(), number(), sheetAt(y), ((rng.nextDouble() - 0.5) * 1.1).toFloat(), (up * (0.6 + 0.7 * rng.nextDouble())).toFloat()))
    }

    private fun add(p: Pop) {
        if (p.due <= time) { pops.add(0, p); return }
        var i = coming.size
        while (i > 0 && coming[i - 1].due > p.due) i -= 1
        coming.add(i, p)
    }

    private fun number() = (rng.nextDouble() * 97).toFloat()
    /** The sheet of flame nearest in front of a point: 0 at the back, 2 at the front. */
    private fun sheetAt(y: Double) = if (y < -0.10) 2f else if (y < 0.08) 1f else 0f

    private val point = FloatArray(2)
    private var seenY = 0f
    private fun seenX(x: Double, y: Double, z: Double): Float {
        Pile.seen(x, y, z, point)
        seenY = point[1]
        return point[0]
    }

    /** The numbers the shaders read (the Pops block in pops.glsl), into [out]. Returns how many there are. */
    fun fill(out: FloatArray): Int {
        out.fill(0f)
        val n = min(MOST, pops.size)
        for (i in 0 until n) {
            val p = pops[i]
            val a = i * 4
            out[a] = p.x; out[a + 1] = p.z; out[a + 2] = (time - p.due).toFloat(); out[a + 3] = p.strength
            val b = (MOST + i) * 4
            out[b] = p.num; out[b + 1] = p.sheet; out[b + 2] = p.vx; out[b + 3] = p.vz
        }
        return n
    }

    companion object {
        const val STEP = 1.0 / 60
        /** The most pops that show at once. */
        const val MOST = 12
        const val FLOATS = MOST * 8
    }
}
