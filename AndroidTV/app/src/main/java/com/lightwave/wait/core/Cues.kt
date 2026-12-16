package com.lightwave.wait.core

import java.util.Locale

/** One moment in a show where the transmitter should put a packet on air. */
data class BandCue(
    /** Seconds from the start of the capture log (before the show's offset is applied). */
    val at: Double,
    val hex: String,
    val durationMs: Int,
)

/**
 * Turns a Magic Maker capture log into band cues.
 *
 * The log is the CSV that Magic Maker writes: first column is the time in milliseconds, second
 * the packet hex. Repeats of the same packet close together are one cue that stays on air for as
 * long as the run lasted; a long run is re-sent every ~11 s, because the transmitter caps one
 * write at 12 s.
 */
object CueBuilder {
    /** Two sightings of the same packet this close (ms) count as one run. */
    const val RUN_GAP_MS = 1_500L
    /** How long a run's packet stays on air past its last sighting (ms). */
    const val TAIL_MS = 400L
    const val MIN_MS = 300
    const val MAX_MS = 12_000
    const val RESEND_EVERY_MS = 11_000L

    class Result(val cues: List<BandCue>, val rows: Int)

    /** Magic Maker's canonical hex: upper-case hex digits, with the 8301 company prefix. */
    fun canonicalHex(hex: String): String {
        val clean = hex.uppercase(Locale.US).filter { it in "0123456789ABCDEF" }
        return if (clean.isEmpty() || clean.startsWith("8301")) clean else "8301$clean"
    }

    fun build(csv: String): Result {
        val rows = ArrayList<Pair<Long, String>>()
        for (raw in csv.split('\n', '\r')) {
            if (raw.isEmpty()) continue
            val cols = raw.split(",", limit = 3)
            if (cols.size < 2) continue
            val t = cols[0].trim(' ', '\t').toLongOrNull() ?: continue
            val hex = canonicalHex(cols[1])
            if (hex.length < 6) continue
            rows.add(Pair(t, hex))
        }
        rows.sortBy { it.first }
        if (rows.isEmpty()) return Result(emptyList(), 0)
        val first = rows[0].first

        // Open run per packet: start and last seen.
        val open = LinkedHashMap<String, LongArray>()
        val cues = ArrayList<BandCue>()

        fun close(hex: String, run: LongArray) {
            val end = run[1] + TAIL_MS
            var t = run[0]
            while (t < end) {
                val len = minOf(end - t, MAX_MS.toLong())
                cues.add(BandCue((t - first) / 1000.0, hex, maxOf(MIN_MS, len.toInt())))
                t += RESEND_EVERY_MS
            }
        }

        for ((t, hex) in rows) {
            val run = open[hex]
            if (run != null) {
                if (t - run[1] <= RUN_GAP_MS) {
                    run[1] = t
                    continue
                }
                close(hex, run)
            }
            open[hex] = longArrayOf(t, t)
        }
        for ((hex, run) in open) close(hex, run)
        cues.sortBy { it.at }
        return Result(cues, rows.size)
    }
}

/**
 * Finds which cue is due as a show plays, so the player fires each cue once and, after a seek,
 * picks up from the new position without replaying everything it skipped.
 */
class CueCursor(private val cues: List<BandCue>, var offset: Double) {
    private var next = 0
    private var lastTime = -1.0

    /** Index of the first cue at or after [time]. */
    private fun firstIndex(time: Double): Int {
        var lo = 0
        var hi = cues.size
        while (lo < hi) {
            val mid = (lo + hi) / 2
            if (cues[mid].at + offset < time) lo = mid + 1 else hi = mid
        }
        return lo
    }

    /**
     * The newest cue that came due since the last call, if any. A jump (seek, or a gap over two
     * seconds) skips ahead instead of firing what was jumped over.
     */
    fun advance(time: Double): BandCue? {
        val last = lastTime
        lastTime = time
        if (last < 0 || time < last || time - last > 2) {
            next = firstIndex(time)
            // Still on air from just before the jump? Fire it so the bands match the picture.
            if (next > 0) {
                val prev = cues[next - 1]
                val endsAt = prev.at + offset + prev.durationMs / 1000.0
                if (endsAt > time + 0.3) {
                    val left = ((endsAt - time) * 1000).toInt()
                    return BandCue(prev.at, prev.hex, maxOf(CueBuilder.MIN_MS, left))
                }
            }
            return null
        }
        var due: BandCue? = null
        while (next < cues.size && cues[next].at + offset <= time) {
            due = cues[next]
            next++
        }
        return due
    }
}
