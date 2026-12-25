package com.lightwave.wait.core

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.sqrt

/**
 * The yule log's flames: a small hot-air simulation. Heat comes off the logs along the bottom, rises,
 * is stirred by the air it moves, and cools into tongues of flame. No recorded fire is played, so it
 * never repeats. The grid is small on purpose: one step is about 11,000 cells of plain sums, light
 * enough for a cheap TV stick, and the picture is stretched smoothly to the screen.
 */
class FireSim(private var random: Long = 88172645463325252L) {
    private val u = FloatArray(N)
    private val v = FloatArray(N)
    private val heat = FloatArray(N)
    private val a = FloatArray(N)
    private val b = FloatArray(N)
    private val c = FloatArray(N)
    private val pressure = FloatArray(N)
    private val spread = FloatArray(N)
    private val curl = FloatArray(N)
    private var time = 0f

    /** How much fire there is right now, roughly 0...1; the light on the bricks follows it. */
    var strength = 0f
        private set

    private fun next(): Float {
        random = random xor (random shl 13)
        random = random xor (random ushr 7)
        random = random xor (random shl 17)
        return (random ushr 40).toFloat() / (1 shl 24)
    }

    /** One thirtieth of a second. */
    fun step() {
        time += 1f
        feed()
        push()
        settle()
        carry()
    }

    /** Heat comes off the logs in patches that wander along them. */
    private fun feed() {
        for (x in 6 until W - 6) {
            val cx = (x - W / 2f) / (W * 0.36f)
            var env = 1 - cx * cx
            if (env <= 0) continue
            env = sqrt(env)
            val n = noise(x * 0.11f, time * 0.022f) * 0.65f + noise(x * 0.27f + 50, time * 0.05f) * 0.35f
            val s = minOf(1f, (n - 0.27f) * 2.6f * env)
            if (s <= 0) continue
            val top = 2 + (3.5f * env).toInt()
            for (y in 1..top) {
                val i = x + y * W
                val t = s * (0.85f + 0.3f * next())
                if (t > heat[i]) {
                    heat[i] += (t - heat[i]) * 0.55f
                    if (v[i] < s) v[i] = s
                }
            }
        }
    }

    /** Hot air rises, eddies keep turning, and a wandering draught leans the flames. */
    private fun push() {
        for (y in 1 until H - 1) for (i in y * W + 1 until y * W + W - 1) {
            curl[i] = 0.5f * (v[i + 1] - v[i - 1] - u[i + W] + u[i - W])
        }
        for (y in 2 until H - 2) for (x in 2 until W - 2) {
            val i = x + y * W
            val gx = abs(curl[i + 1]) - abs(curl[i - 1])
            val gy = abs(curl[i + W]) - abs(curl[i - W])
            val e = 0.12f * curl[i] / (sqrt(gx * gx + gy * gy) + 1e-4f)
            u[i] += gy * e
            v[i] += -gx * e + 0.12f * heat[i]
            if (heat[i] > 0.03f) {
                u[i] += (noise(x * 0.13f, y * 0.13f - time * 0.16f) - 0.5f) * 0.24f +
                    (noise(x * 0.31f + 9, y * 0.31f - time * 0.4f) - 0.5f) * 0.12f
            }
        }
    }

    /** Air doesn't pile up: takes out whatever the pushes squeezed together. */
    private fun settle() {
        val p = pressure
        for (y in 1 until H - 1) for (i in y * W + 1 until y * W + W - 1) {
            spread[i] = -0.5f * (u[i + 1] - u[i - 1] + v[i + W] - v[i - W])
        }
        for (k in 0 until 10) {
            for (y in 1 until H - 1) for (i in y * W + 1 until y * W + W - 1) {
                p[i] += ((spread[i] + p[i - 1] + p[i + 1] + p[i - W] + p[i + W]) * 0.25f - p[i]) * 1.6f
            }
            for (x in 0 until W) {
                p[x] = p[x + W]
                p[x + (H - 1) * W] = 0f
            }
            for (y in 0 until H) {
                p[y * W] = p[y * W + 1]
                p[y * W + W - 1] = p[y * W + W - 2]
            }
        }
        for (y in 1 until H - 1) for (i in y * W + 1 until y * W + W - 1) {
            u[i] -= 0.5f * (p[i + 1] - p[i - 1])
            v[i] -= 0.5f * (p[i + W] - p[i - W])
        }
    }

    /** Everything moves with the air, and heat fades on the way up. */
    private fun carry() {
        for (y in 1 until H - 1) for (i in y * W + 1 until y * W + W - 1) {
            a[i] = u[i] + 0.12f * (u[i - 1] + u[i + 1] + u[i - W] + u[i + W] - 4 * u[i])
            b[i] = v[i] + 0.12f * (v[i - 1] + v[i + 1] + v[i - W] + v[i + W] - 4 * v[i])
        }
        System.arraycopy(heat, 0, c, 0, N)
        var sum = 0f
        for (y in 1 until H - 1) {
            val high = y / H.toFloat()
            for (x in 1 until W - 1) {
                val i = x + y * W
                val q = (x - W / 2f) / (W * 0.5f)
                val sx = (x - a[i] + 0.35f * q * high).coerceIn(0.5f, W - 1.5f)
                val sy = (y - b[i] - (1 - q * q)).coerceIn(0.5f, H - 1.5f)
                val xi = sx.toInt()
                val yi = sy.toInt()
                val fx = sx - xi
                val fy = sy - yi
                val j = xi + yi * W
                val k0 = (1 - fx) * (1 - fy)
                val k1 = fx * (1 - fy)
                val k2 = (1 - fx) * fy
                val k3 = fx * fy
                u[i] = (a[j] * k0 + a[j + 1] * k1 + a[j + W] * k2 + a[j + W + 1] * k3) * 0.992f
                v[i] = (b[j] * k0 + b[j + 1] * k1 + b[j + W] * k2 + b[j + W + 1] * k3) * 0.992f
                var t = c[j] * k0 + c[j + 1] * k1 + c[j + W] * k2 + c[j + W + 1] * k3
                t -= 0.010f + 0.052f * t * (1.15f - t) * (0.6f + 1.2f * high)
                heat[i] = if (t > 0) t else 0f
                sum += heat[i]
            }
        }
        for (x in 0 until W) {
            heat[x] = 0f
            v[x] = 0f
            heat[x + (H - 1) * W] = 0f
            v[x + (H - 1) * W] = v[x + (H - 2) * W]
        }
        for (y in 0 until H) {
            u[y * W] = 0f
            u[y * W + W - 1] = 0f
        }
        strength += (minOf(1f, sum / (N * 0.12f)) - strength) * 0.25f
    }

    /**
     * Writes the flames as opaque-black-to-fire colours, [OUT_W] x [OUT_H], top row first. Black
     * means no flame, so the picture is laid over the scene with a screen or additive blend.
     */
    fun paint(out: IntArray) {
        for (y in 0 until OUT_H) {
            val sy = (OUT_H - 1 - y) / SCALE.toFloat()
            val yi = minOf(sy.toInt(), H - 2)
            val fy = minOf(1f, sy - yi)
            for (x in 0 until OUT_W) {
                val sx = x / SCALE.toFloat()
                val xi = minOf(sx.toInt(), W - 2)
                val fx = minOf(1f, sx - xi)
                val j = xi + yi * W
                val t = (heat[j] * (1 - fx) + heat[j + 1] * fx) * (1 - fy) + (heat[j + W] * (1 - fx) + heat[j + W + 1] * fx) * fy
                out[x + y * OUT_W] = COLORS[(t * (COLORS.size - 1)).toInt().coerceIn(0, COLORS.size - 1)]
            }
        }
    }

    companion object {
        const val W = 128
        const val H = 84
        private const val N = W * H
        private const val SCALE = 2
        const val OUT_W = W * SCALE
        const val OUT_H = H * SCALE

        /** Black, deep red, orange, yellow, nearly white. */
        val COLORS: IntArray = run {
            val stops = arrayOf(
                floatArrayOf(0f, 0f, 0f, 0f),
                floatArrayOf(0.10f, 0.10f, 0.012f, 0f),
                floatArrayOf(0.22f, 0.55f, 0.09f, 0.01f),
                floatArrayOf(0.38f, 0.95f, 0.30f, 0.03f),
                floatArrayOf(0.55f, 1f, 0.55f, 0.08f),
                floatArrayOf(0.75f, 1f, 0.78f, 0.22f),
                floatArrayOf(1f, 1f, 0.92f, 0.42f),
            )
            IntArray(1024) { i ->
                val t = i / 1023f
                var s = 0
                while (s < stops.size - 2 && t > stops[s + 1][0]) s++
                val f = (t - stops[s][0]) / (stops[s + 1][0] - stops[s][0])
                var color = 0xFF
                for (k in 1..3) {
                    val q = stops[s][k] + (stops[s + 1][k] - stops[s][k]) * f
                    color = (color shl 8) or (q * 255).toInt()
                }
                color
            }
        }

        private fun hash(x: Int, y: Int): Float {
            var h = x * 374761393 + y * 668265263
            h = (h xor (h ushr 13)) * 1274126177
            h = h xor (h ushr 16)
            return (h and 0xFFFFFF).toFloat() / 0x1000000
        }

        /** Smooth random hills between 0 and 1. */
        private fun noise(x: Float, y: Float): Float {
            val xf = floor(x)
            val yf = floor(y)
            val xi = xf.toInt()
            val yi = yf.toInt()
            var fx = x - xf
            var fy = y - yf
            fx = fx * fx * (3 - 2 * fx)
            fy = fy * fy * (3 - 2 * fy)
            val l = hash(xi, yi) * (1 - fx) + hash(xi + 1, yi) * fx
            val r = hash(xi, yi + 1) * (1 - fx) + hash(xi + 1, yi + 1) * fx
            return l * (1 - fy) + r * fy
        }
    }
}
