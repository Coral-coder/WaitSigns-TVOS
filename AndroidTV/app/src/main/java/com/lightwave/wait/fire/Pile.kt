package com.lightwave.wait.fire

import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/** Eased step from 0 at [a] to 1 at [b]. */
internal fun ease(a: Double, b: Double, x: Double): Double {
    val t = ((x - a) / (b - a)).coerceIn(0.0, 1.0)
    return t * t * (3 - 2 * t)
}

/** One log. Metres: x across the hearth, y away from you, z up. */
class Log(val seed: Double, yaw: Double, x: Double, y: Double, z: Double, var age: Double = 0.0) {
    /** Its radius when new, and half its length. */
    val r0 = 0.083 + 0.008 * seed
    val half = 0.425 + 0.02 * ((seed * 7.3) % 1)
    /** Its two ends, and the two sides of the place where it burns through. */
    var p: Array<DoubleArray>
    /** Where those were a moment ago. */
    var o: Array<DoubleArray>
    val cut = 0.05 * sin(seed * 40.0)
    var broke = false
    var brokeAt = 0.0
    var roll = 0.0
    var spin = 0.0
    var down = true
    /** Seconds a thrown log has been in the air. */
    var air = 0.0

    init {
        val c = cos(yaw) * half
        val q = sin(yaw) * half
        p = arrayOf(doubleArrayOf(x - c, y - q, z), doubleArrayOf(x, y, z), doubleArrayOf(x, y, z), doubleArrayOf(x + c, y + q, z))
        o = Array(4) { p[it].clone() }
    }

    /** The radius it has left. */
    val left: Double get() = r0 * (1 - 0.14 * ease(0.10, 0.50, age) - 0.50 * ease(0.50, 0.97, age)) * (1 - ease(1.0, 1.05, age))
    val hot: Double get() = ease(0.0, 0.05, age) * (1 - 0.55 * ease(0.85, 1.0, age))
    /** When it will burn through, as a share of its life. */
    val breaksAt: Double get() = 0.62 + 0.10 * seed

    fun copy(): Log {
        val l = Log(seed, 0.0, 0.0, 0.0, 0.0, age)
        for (k in 0 until 4) { l.p[k] = p[k].clone(); l.o[k] = o[k].clone() }
        l.broke = broke; l.brokeAt = brokeAt; l.roll = roll; l.spin = spin; l.down = down; l.air = air
        return l
    }
}

/**
 * The logs on the fire: how they fly, land, settle, burn, break and fall in. Each log keeps its own age and
 * they all burn at the same rate. Nothing here draws; it says where the wood is and how far it has burnt.
 */
class Pile private constructor(private val rng: Random) {
    /** Something that happened to the wood, where, and how hard (0...1). */
    class Event(val broke: Boolean, val x: Double, val y: Double, val z: Double, val strength: Double)

    var logs = ArrayList<Log>()
        private set
    /** Height of the coals and of the ash, in metres, and how hot the bed is. */
    var coal = 0.036
        private set
    var ash = 0.006
        private set
    var heat = 0.95
        private set
    val events = ArrayList<Event>()
    /** Above zero while something is moving, so the picture of the wood has to keep up. */
    var moving = 0.0
        private set

    constructor(seed: Long) : this(Random(seed)) {
        light()
    }

    /** Lays one log that has already caught. */
    private fun light() {
        logs.add(Log(rng.nextDouble(), 0.24, 0.0, 0.02, GRATE + 0.088, 0.12))
        coal = max(coal, 0.036); ash = max(ash, 0.006); heat = max(heat, 0.95)
    }

    /** Seconds since anything last landed or broke. */
    private var rest = 9.0

    fun copy(): Pile {
        val c = Pile(Random(0))
        for (l in logs) c.logs.add(l.copy())
        c.coal = coal; c.ash = ash; c.heat = heat; c.moving = moving; c.rest = rest
        return c
    }

    /** How many logs are still burning, or on their way in. */
    val burning: Int get() = logs.count { it.age < 1 }
    val isOut: Boolean get() = burning == 0

    /** Throws a log in, harder for more [power] (0...1). False when three are already on. */
    fun toss(power: Double): Boolean {
        if (burning >= MOST) return false
        val pw = power.coerceIn(0.0, 1.0)
        val on = logs.filter { it.age < 0.75 }
        fun way(l: Log) = if (l.p[3][1] > l.p[0][1]) 1.0 else -1.0
        val ty: Double
        val sg: Double
        when (on.size) {
            0 -> { ty = 0.02; sg = if (rng.nextDouble() < 0.5) 1.0 else -1.0 }
            1 -> { ty = if (on[0].p[1][1] > 0.0) -0.095 else 0.105; sg = way(on[0]) }
            else -> { ty = on.sumOf { it.p[1][1] } / on.size; sg = -way(on[0]) }
        }
        val yaw = sg * (0.20 + 0.10 * rng.nextDouble())
        val tx = (rng.nextDouble() - 0.5) * 0.06
        var top = GRATE + 0.09
        for (l in on) if (on.size > 1 || abs(l.p[1][1] - ty) < 0.12) top = max(top, max(l.p[1][2], l.p[2][2]) + l.left + 0.09)
        val x0 = 0.10 * sg
        val y0 = -1.55
        val z0 = 0.02
        val l = Log(rng.nextDouble(), yaw + 0.5 * sg, x0, y0, z0)
        val time = 0.62 - 0.20 * pw
        val v = doubleArrayOf((tx - x0) / time, (ty - y0) / time, (top + 0.05 - z0 + 0.5 * G * time * time) / time)
        val turn = -0.5 * sg / time
        l.spin = (rng.nextDouble() - 0.5) * 6 + 5 * sg
        l.roll = -l.spin * time
        l.down = false
        for (k in 0 until 4) {
            val rx = l.p[k][0] - x0
            val ry = l.p[k][1] - y0
            l.o[k][0] = l.p[k][0] - (v[0] - turn * ry) * H
            l.o[k][1] = l.p[k][1] - (v[1] + turn * rx) * H
            l.o[k][2] = l.p[k][2] - v[2] * H
        }
        logs.add(l)
        return true
    }

    /** Moves on by a sixtieth of a second of falling and [dt] seconds of burning. */
    fun step(dt: Double) {
        for (l in logs) if (l.down) l.age += dt / LIFE else l.air += H
        val alight = logs.sumOf { ease(0.0, 0.06, it.age) * (1 - ease(0.75, 1.0, it.age)) }
        val falling = logs.sumOf { ease(0.15, 0.45, it.age) * (1 - ease(0.95, 1.05, it.age)) }
        coal = min(0.075, coal + dt * (falling * 0.052 / LIFE * 1.4 - coal * 0.65 / LIFE))
        ash = min(0.030, ash + dt * coal * 0.10 / LIFE)
        val want = min(1.0, 0.55 * alight + 0.45 * min(1.0, falling) + 0.25 * min(1.0, alight))
        heat += (want - heat) * (1 - exp(-dt / (if (want > heat) 40.0 else 900.0)))
        logs.removeAll { it.age >= 1.05 }
        for (l in logs) if (!l.broke && l.age > l.breaksAt) {
            l.broke = true
            l.brokeAt = l.age
            events.add(Event(true, l.p[1][0], l.p[1][1], l.p[1][2], 1.0))
            moving = 1.0
            rest = 0.0
            for (k in 1..2) l.o[k][2] += 0.004
        }
        moving = max(0.0, moving - H)
        rest += H
        settle()
    }

    private fun ends(l: Log) = if (l.broke) BROKEN else WHOLE

    private fun settle() {
        val bed = 0.02 + coal * 0.8
        for (l in logs) {
            val damp = if (l.down) 0.94 else 1.0
            for (k in 0 until 4) {
                val p = l.p[k]
                val o = l.o[k]
                for (i in 0 until 3) {
                    val v = p[i] - o[i]
                    o[i] = p[i]
                    p[i] += v * damp - (if (i == 2) G * H * H else 0.0)
                }
            }
            if (l.down) l.spin *= 0.90
            l.roll += l.spin * H
        }
        for (round in 0 until 8) {
            for (l in logs) {
                val a = l.p[0]
                val b = l.p[3]
                val q = (l.cut + l.half) / (2 * l.half)
                if (!l.broke) {
                    keep(a, b, 2 * l.half)
                    for (i in 0 until 3) { l.p[1][i] = a[i] + (b[i] - a[i]) * q; l.p[2][i] = l.p[1][i] }
                } else {
                    keep(a, l.p[1], 2 * l.half * q)
                    keep(l.p[2], b, 2 * l.half * (1 - q))
                }
            }
            for (i in logs.indices) {
                val l = logs[i]
                for (e in ends(l)) floor(l, e, bed)
                for (j in i + 1 until logs.size) for (e in ends(l)) for (f in ends(logs[j])) touch(l, e, logs[j], f)
            }
        }
        for (l in logs) {
            // The basket's ends keep a log from sliding out sideways.
            val x = 0.5 * (l.p[0][0] + l.p[3][0])
            val over = x - x.coerceIn(-0.07, 0.07)
            if (l.down && over != 0.0) for (k in 0 until 4) { l.p[k][0] -= over * 0.35; l.o[k][0] -= over * 0.35 }
            if (!l.broke) {
                val q = (l.cut + l.half) / (2 * l.half)
                for (k in 1..2) for (i in 0 until 3) {
                    l.p[k][i] = l.p[0][i] + (l.p[3][i] - l.p[0][i]) * q
                    l.o[k][i] = l.o[0][i] + (l.o[3][i] - l.o[0][i]) * q
                }
            }
            if (!l.down) { moving = max(moving, 0.5); continue }
            // Bark grips: a slow creep is no movement at all, and after a moment nothing rocks any more.
            val grip = 0.035 + 0.30 * ease(1.5, 4.0, rest)
            for (k in 0 until 4) {
                val p = l.p[k]
                val o = l.o[k]
                val dx = p[0] - o[0]
                val dy = p[1] - o[1]
                val dz = p[2] - o[2]
                val speed = sqrt(dx * dx + dy * dy + dz * dz) / H
                if (speed < grip) {
                    o[0] = p[0]; o[1] = p[1]; o[2] = p[2]
                } else {
                    o[0] = p[0] - dx * 0.80
                    o[1] = p[1] - dy * 0.80
                }
                if (speed > max(0.10, grip)) moving = max(moving, 0.25)
            }
        }
    }

    private fun keep(a: DoubleArray, b: DoubleArray, length: Double) {
        val dx = b[0] - a[0]
        val dy = b[1] - a[1]
        val dz = b[2] - a[2]
        val n = max(1e-6, sqrt(dx * dx + dy * dy + dz * dz))
        val k = 0.5 * (n - length) / n
        a[0] += dx * k; a[1] += dy * k; a[2] += dz * k
        b[0] -= dx * k; b[1] -= dy * k; b[2] -= dz * k
    }

    private fun land(l: Log, x: Double, y: Double, z: Double) {
        if (l.down) return
        var s = 0.0
        for (i in 0 until 3) s += (l.p[1][i] - l.o[1][i]) * (l.p[1][i] - l.o[1][i])
        l.down = true
        l.spin *= 0.35
        events.add(Event(false, x, y, z, min(1.0, sqrt(s) / H / 5.0)))
        moving = 1.2
        rest = 0.0
        // Its weight goes into the pile, not back up.
        for (k in 0 until 4) for (i in 0 until 3) l.o[k][i] = l.p[k][i] - (l.p[k][i] - l.o[k][i]) * (if (i < 2) 0.30 else 0.35)
    }

    private fun floor(l: Log, ends: IntArray, bed: Double) {
        val r = l.left * 0.95
        for (k in ends) {
            val p = l.p[k]
            val on = abs(p[0]) < 0.47 && p[1] > -0.22 && p[1] < 0.28
            var gone = ease(0.86, 1.0, l.age)
            // Burnt through, the inner ends drop between the bars and sink into the coals.
            if (l.broke && (k == 1 || k == 2)) gone = max(gone, 0.38 + 0.50 * ease(0.0, 0.16, l.age - l.brokeAt))
            val z = (if (on) GRATE * (1 - gone) + bed * gone else if (abs(p[1]) > 0.3) 0.0 else GRATE) + r
            if (p[2] < z && p[1] > -0.45) {
                land(l, p[0], p[1], p[2])
                p[2] = z
            }
            if (l.down && r < 0.235 && p[1] - r < -0.235 && p[2] < GRATE + 0.12) p[1] = -0.235 + r
            if (p[1] + r > 0.262) p[1] = 0.262 - r
        }
    }

    private fun touch(l: Log, e: IntArray, w: Log, f: IntArray) {
        val a = l.p[e[0]]
        val b = l.p[e[1]]
        val c = w.p[f[0]]
        val d = w.p[f[1]]
        var uu = 0.0; var vv = 0.0; var vr = 0.0; var uv = 0.0; var ur = 0.0
        for (i in 0 until 3) {
            val u = b[i] - a[i]
            val v = d[i] - c[i]
            val r = a[i] - c[i]
            uu += u * u; vv += v * v; vr += v * r; uv += u * v; ur += u * r
        }
        uu = max(uu, 1e-9); vv = max(vv, 1e-9)
        val den = uu * vv - uv * uv
        val s0 = if (den > 1e-9) ((uv * vr - ur * vv) / den).coerceIn(0.0, 1.0) else 0.5
        val t = ((uv * s0 + vr) / vv).coerceIn(0.0, 1.0)
        press(l, a, b, w, c, d, ((uv * t - ur) / uu).coerceIn(0.0, 1.0), t)
        // Nearly side by side, they touch along their length: press at both ends of it as well.
        press(l, a, b, w, c, d, 0.12, beside(a, b, c, d, 0.12))
        press(l, a, b, w, c, d, 0.88, beside(a, b, c, d, 0.88))
    }

    private fun beside(a: DoubleArray, b: DoubleArray, c: DoubleArray, d: DoubleArray, s: Double): Double {
        var dot = 0.0
        var len = 0.0
        for (i in 0 until 3) {
            val v = d[i] - c[i]
            dot += (a[i] + (b[i] - a[i]) * s - c[i]) * v
            len += v * v
        }
        return (dot / max(len, 1e-9)).coerceIn(0.0, 1.0)
    }

    private fun press(l: Log, a: DoubleArray, b: DoubleArray, w: Log, c: DoubleArray, d: DoubleArray, s: Double, t: Double) {
        val g = DoubleArray(3) { a[it] + (b[it] - a[it]) * s - c[it] - (d[it] - c[it]) * t }
        val n = sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2])
        val reach = (l.left + w.left) * 0.97
        if (n >= reach || n < 1e-6) return
        for (x in arrayOf(l, w)) if (!x.down) land(x, a[0] + (b[0] - a[0]) * s, a[1] + (b[1] - a[1]) * s, a[2] + (b[2] - a[2]) * s)
        val k = (reach - n) / n / ((1 - s) * (1 - s) + s * s + (1 - t) * (1 - t) + t * t)
        // The one underneath is held down by the weight on it: it hardly slides.
        val up = (g[2] / n * 2.0).coerceIn(-1.0, 1.0)
        for (i in 0 until 3) {
            val q = g[i] * k
            val x = if (i < 2) 1 - 0.94 * max(0.0, -up) else 1.0
            val y = if (i < 2) 1 - 0.94 * max(0.0, up) else 1.0
            a[i] += q * (1 - s) * x
            b[i] += q * s * x
            c[i] -= q * (1 - t) * y
            d[i] -= q * t * y
        }
    }

    /**
     * The numbers the shaders read (the Pile block in pile.glsl), into [out], 27 x 4 of them.
     * [steps] is how finely to look; [fine] how fine the pictures are to be read.
     */
    fun fill(out: FloatArray, steps: Float, fine: FloatArray, brand: Boolean) {
        out.fill(0f)
        var n = 0
        fun piece(l: Log, a: DoubleArray, b: DoubleArray, from: Double, to: Double, broken: Int) {
            if (n >= 6) return
            val r = l.left
            if (r <= 0.002) return
            put(out, n, a[0], a[1], a[2], r)
            put(out, 6 + n, b[0], b[1], b[2], l.r0)
            put(out, 12 + n, from, to, min(1.0, l.age), l.seed)
            put(out, 18 + n, cos(l.roll), sin(l.roll), l.hot, broken.toDouble())
            n += 1
        }
        // Newest first: should there ever be more pieces than places, it is the dust of the oldest that goes.
        for (l in logs.asReversed()) {
            if (l.broke) {
                piece(l, l.p[0], l.p[1], -l.half, l.cut, 2)
                piece(l, l.p[2], l.p[3], l.cut, l.half, 1)
            } else {
                piece(l, l.p[0], l.p[3], -l.half, l.half, 0)
            }
        }
        put(out, 24, coal, ash, heat, steps.toDouble())
        for (i in 0 until 4) out[25 * 4 + i] = fine[i]
        out[26 * 4] = if (brand) 1f else 0f
    }

    private fun put(out: FloatArray, row: Int, x: Double, y: Double, z: Double, w: Double) {
        out[row * 4] = x.toFloat(); out[row * 4 + 1] = y.toFloat(); out[row * 4 + 2] = z.toFloat(); out[row * 4 + 3] = w.toFloat()
    }

    companion object {
        /** Seconds a log burns, from the first flame to ash. */
        const val LIFE = 3600.0
        /** The most logs on the fire at once. */
        const val MOST = 3
        const val FLOATS = 27 * 4
        private const val GRATE = 0.115
        private const val G = 9.8
        private const val H = 1.0 / 60
        private val WHOLE = arrayOf(intArrayOf(0, 3))
        private val BROKEN = arrayOf(intArrayOf(0, 1), intArrayOf(2, 3))

        /** Where a point of the hearth is in the picture, in the shaders' metres (x across, y up). */
        fun seen(x: Double, y: Double, z: Double, out: FloatArray) {
            // The same eye as in room.frag: at (0, -2.62, 0.50), looking at (0, 0, 0.375).
            val n = sqrt(2.62 * 2.62 + 0.125 * 0.125)
            val fy = 2.62 / n
            val fz = -0.125 / n
            val dy = y + 2.62
            val dz = z - 0.50
            val far = dy * fy + dz * fz
            val sx = x / far / 0.290323
            val sy = (dz * fy - dy * fz) / far / 0.163306
            out[0] = (-0.76065 + (sx * 0.5 + 0.5) * 1.5213).toFloat()
            out[1] = (-0.0560 + (sy * 0.5 + 0.5) * 0.8557).toFloat()
        }
    }
}
