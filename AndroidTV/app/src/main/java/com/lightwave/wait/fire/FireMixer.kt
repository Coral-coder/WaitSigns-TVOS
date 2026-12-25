package com.lightwave.wait.fire

import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.tanh
import kotlin.random.Random

/** Puts the crackles and the roar together, one short piece of sound at a time. Knows nothing of Android. */
class FireMixer(seed: Long = 7) {
    private class Voice(val from: Int, val count: Int, val at: Long, val left: Float, val right: Float) { var done = 0 }

    private var wave = ShortArray(0)
    private val grains = HashMap<Noise, List<IntArray>>()
    private val waiting = ArrayList<Voice>()
    private val rng = Random(seed)
    private var last = -1
    @Volatile var strength = 0f
    private var level = 0f
    private var gain = 0f
    private var noise = 0x2545F491
    private var low1 = 0f; private var low2 = 0f; private var low3 = 0f
    private var mid1 = 0f; private var mid2 = 0f
    private var high1 = 0f
    private var sway = 0f; private var swayTo = 0f; private var swayLeft = 0

    fun load(wav: ByteArray, index: String) {
        // A plain 16-bit WAV: the sound starts after its 44-byte heading.
        val b = ByteBuffer.wrap(wav, 44, wav.size - 44).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val w = ShortArray(b.remaining())
        b.get(w)
        val o = JSONObject(index)
        synchronized(this) {
            wave = w
            for (n in Noise.values()) {
                val a = o.getJSONArray(n.name.lowercase(java.util.Locale.US))
                grains[n] = (0 until a.length()).map { intArrayOf(a.getJSONArray(it).getInt(0), a.getJSONArray(it).getInt(1)) }
            }
        }
    }

    /** Sets [cue] to be heard at [at] (System.nanoTime). */
    fun add(cue: Cue, at: Long) = synchronized(this) {
        val all = grains[cue.noise] ?: return
        // The harder it cracked, the later in the list; never the same one twice running.
        val s = when (cue.noise) {
            Noise.TICK -> cue.strength / 0.20f
            Noise.POP -> (cue.strength - 0.20f) / 0.38f
            Noise.SNAP -> (cue.strength - 0.58f) / 0.42f
            else -> rng.nextFloat()
        }
        var i = (s * all.size + rng.nextFloat() * 3 - 1.5f).toInt().coerceIn(0, all.size - 1)
        val g = all[i]
        if (g[0] == last && all.size > 1) i = (i + 1) % all.size
        last = all[i][0]
        val loud = when (cue.noise) {
            Noise.TICK -> 0.14f + 1.0f * cue.strength
            Noise.POP -> 0.26f + 0.55f * cue.strength
            Noise.SNAP -> 0.55f + 0.40f * cue.strength
            Noise.LAND -> 0.95f * cue.strength
            Noise.BREAK -> 0.80f
        } * (0.85f + 0.3f * rng.nextFloat())
        // It comes from where it is in the hearth, gently: this is a fireplace across a room.
        val p = (0.5 + (cue.side / 0.5).coerceIn(-1.0, 1.0) * 0.26) * PI / 2
        waiting.add(Voice(all[i][0], all[i][1], at, (loud * cos(p) * 1.30).toFloat(), (loud * sin(p) * 1.30).toFloat()))
        if (waiting.size > 48) waiting.removeAt(0)
    }

    private fun white(): Float {
        noise = noise xor (noise shl 13); noise = noise xor (noise ushr 17); noise = noise xor (noise shl 5)
        return noise / 2147483648f
    }

    /** Fills [out] with [n] pairs of samples, the first of which is heard at [heard]. */
    fun mix(out: ShortArray, n: Int, heard: Long, scratch: FloatArray = buffer(n)) {
        scratch.fill(0f, 0, n * 2)
        synchronized(this) {
            val it = waiting.iterator()
            while (it.hasNext()) {
                val v = it.next()
                var i = if (v.done > 0) 0 else max(0L, (v.at - heard) * RATE / 1_000_000_000L).toInt()
                if (i >= n) continue
                // Far too late to belong to what is on the screen: let it go.
                if (v.done == 0 && heard - v.at > 250_000_000L) { it.remove(); continue }
                while (i < n && v.done < v.count) {
                    val s = wave[v.from + v.done] / 32768f
                    scratch[i * 2] += s * v.left
                    scratch[i * 2 + 1] += s * v.right
                    v.done += 1
                    i += 1
                }
                if (v.done >= v.count) it.remove()
            }
        }
        val want = min(1.2f, strength)
        for (i in 0 until n) {
            level += (want - level) * 0.00012f
            gain += (1f - gain) * 0.00004f
            if (swayLeft-- <= 0) { swayTo = rng.nextFloat(); swayLeft = 3000 + rng.nextInt(9000) }
            sway += (swayTo - sway) * 0.0002f
            val w = white()
            // A low flutter, a breath in the middle, and a faint hiss from the embers.
            low1 += (w - low1) * 0.012f; low2 += (low1 - low2) * 0.012f; low3 += (low2 - low3) * 0.0022f
            mid1 += (w - mid1) * 0.075f; mid2 += (mid1 - mid2) * 0.030f
            high1 += (w - high1) * 0.45f
            val body = (0.25f + 0.75f * level) * (0.70f + 0.60f * sway)
            val roar = (low2 - low3) * 1.55f * body + (mid1 - mid2) * 0.050f * body + (w - high1) * 0.0045f * (0.4f + 0.6f * level)
            val wide = (mid1 - mid2) * 0.012f * body
            out[i * 2] = (tanh((scratch[i * 2] + roar + wide) * gain) * 32000f).toInt().toShort()
            out[i * 2 + 1] = (tanh((scratch[i * 2 + 1] + roar - wide) * gain) * 32000f).toInt().toShort()
        }
    }

    /** The last of it, dying away. */
    fun hush(out: ShortArray, n: Int) {
        mix(out, n, 0L)
        for (i in 0 until n) {
            val f = 1f - i / n.toFloat()
            out[i * 2] = (out[i * 2] * f).toInt().toShort()
            out[i * 2 + 1] = (out[i * 2 + 1] * f).toInt().toShort()
        }
    }

    private var kept = FloatArray(0)
    private fun buffer(n: Int): FloatArray { if (kept.size < n * 2) kept = FloatArray(n * 2); return kept }

    companion object { const val RATE = 44100 }
}
