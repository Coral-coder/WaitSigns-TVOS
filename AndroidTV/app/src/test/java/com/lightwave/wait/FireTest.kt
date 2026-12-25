package com.lightwave.wait

import com.lightwave.wait.core.MemoryKeyValue
import com.lightwave.wait.core.YuleChoices
import com.lightwave.wait.fire.Cue
import com.lightwave.wait.fire.Detail
import com.lightwave.wait.fire.FireMixer
import com.lightwave.wait.fire.FireShow
import com.lightwave.wait.fire.Noise
import com.lightwave.wait.fire.Pace
import com.lightwave.wait.fire.Pile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs

/** The yule log's logs, pops and sound, checked on a computer. */
class FireTest {
    private fun run(p: Pile, seconds: Double, dt: Double = 1.0 / 60) { var t = 0.0; while (t < seconds) { p.step(dt); t += dt } }

    @Test fun threeLogsAtMostAndEachLandsOnTheFire() {
        for (seed in 0L until 40L) {
            val p = Pile(seed)
            run(p, 1.0)
            assertEquals(1, p.burning)
            for (n in 2..3) {
                assertTrue(p.toss((seed % 5) / 4.0))
                run(p, 5.0)
                val landed = p.events.filter { !it.broke }
                assertEquals("seed $seed", 1, landed.size)
                assertTrue(landed[0].strength > 0.2)
                p.events.clear()
                assertEquals(n, p.burning)
                assertEquals("still moving, seed $seed", 0.0, p.moving, 0.0)
            }
            assertFalse(p.toss(1.0))
            assertEquals(3, p.burning)
            for (l in p.logs) for (q in l.p) {
                assertTrue("seed $seed x ${q[0]}", abs(q[0]) < 0.62)
                assertTrue("seed $seed y ${q[1]}", q[1] > -0.26 && q[1] < 0.27)
                assertTrue("seed $seed z ${q[2]}", q[2] > 0.15 && q[2] < 0.60)
            }
        }
    }

    @Test fun eachLogKeepsItsOwnAgeAndNoneIsAddedByItself() {
        val p = Pile(4)
        run(p, 600.0, 0.5)
        p.toss(0.5)
        run(p, 2.0)
        run(p, 600.0, 0.5)
        p.toss(0.5)
        run(p, 2.0)
        val (a, b, c) = p.logs.map { it.age }
        assertEquals(0.12 + 600 / Pile.LIFE, a - b, 0.002)
        assertEquals(600 / Pile.LIFE, b - c, 0.002)
        // Left alone, it burns down to coals, and stays so.
        run(p, Pile.LIFE * 1.2, 0.5)
        assertTrue(p.isOut)
        assertEquals(0, p.logs.size)
        assertEquals(3, p.events.count { it.broke })
        val warm = p.heat
        run(p, 1800.0, 0.5)
        assertTrue(p.logs.isEmpty() && p.heat < warm && p.coal > 0)
        // And there is room for a log again.
        assertTrue(p.toss(0.2))
        run(p, 3.0)
        assertEquals(1, p.burning)
    }

    @Test fun aLogLastsAboutAnHour() {
        val p = Pile(9)
        var t = 0.0
        val from = p.logs[0].age
        while (!p.isOut) { p.step(0.5); t += 0.5 }
        assertEquals(3600.0 * (1 - from), t, 5.0)
    }

    /** Every pop on the screen has its own sound, set for the same instant, at both speeds. */
    @Test fun everyPopIsHeardWhenItIsSeen() {
        for (speed in doubleArrayOf(1.0, 0.5)) {
            val show = FireShow(11)
            val dt = 1.0 / 30
            var wall = 0.0
            val heard = ArrayList<Pair<Double, Float>>()
            val seen = HashMap<Any, Pair<Double, Float>>()
            repeat(30 * 60) {
                show.advance(dt, speed)
                wall += dt
                for (c in show.cues) if (c.noise.ordinal <= Noise.SNAP.ordinal) heard.add(Pair(wall + c.wait, c.strength))
                show.cues.clear()
                for (q in show.pops) seen.getOrPut(q) { Pair(wall - (show.time - q.due) / speed, q.strength) }
            }
            assertTrue("${seen.size} pops", seen.size > (if (speed == 1.0) 90 else 45))
            for ((at, strength) in seen.values) {
                val gap = heard.filter { it.second == strength }.minOf { abs(it.first - at) }
                assertTrue("a pop of $strength is $gap s from its sound", gap < 0.005)
            }
        }
    }

    @Test fun theThudIsSetForTheMomentItLands() {
        for (speed in doubleArrayOf(1.0, 0.5)) for (seed in 0L until 12L) {
            val show = FireShow(seed)
            val dt = 1.0 / 30
            repeat(40) { show.advance(dt, speed) }
            show.cues.clear()
            assertTrue(show.toss(0.6, speed))
            val thud = show.cues.single { it.noise == Noise.LAND }
            var wall = 0.0
            while (show.pile.logs.any { !it.down }) { show.advance(dt, speed); wall += dt }
            assertEquals("seed $seed speed $speed", wall, thud.wait, dt + 0.002)
        }
    }

    @Test fun theSoundStartsOnTheSampleItWasSetFor() {
        val m = FireMixer()
        m.load(File("src/main/assets/fire/crackle.wav").readBytes(), File("src/main/assets/fire/crackle.json").readText())
        val n = 512
        val out = ShortArray(n * 2)
        // The gain comes up slowly at first.
        for (i in 0 until 900) m.mix(out, n, i * n * 1_000_000_000L / 44100)
        val from = 900L * n
        val at = from + 3 * n + 100
        m.add(Cue(Noise.SNAP, 1f, 0f, 0.0), at * 1_000_000_000L / 44100)
        var first = -1L
        for (i in 0 until 8) {
            m.mix(out, n, (from + i * n) * 1_000_000_000L / 44100)
            for (k in 0 until n) if (first < 0 && abs(out[k * 2].toInt()) > 3000) first = from + i * n + k
        }
        assertTrue("set for $at, heard at $first", first - at in -2..60)
    }

    @Test fun theSwitchesStartOffAndAreKept() {
        val kv = MemoryKeyValue()
        val a = YuleChoices(kv)
        assertFalse(a.halfSpeed)
        assertFalse(a.brand)
        a.halfSpeed = true
        a.brand = true
        val b = YuleChoices(kv)
        assertTrue(b.halfSpeed && b.brand)
        b.brand = false
        assertTrue(YuleChoices(kv).halfSpeed && !YuleChoices(kv).brand)
    }

    @Test fun aTvThatFallsBehindGetsALighterPicture() {
        val p = Pace()
        repeat(1000) { assertEquals(1, p.after(0.010, 1.0 / 30, 1.0 / 30, 1)) }
        var level = 1
        repeat(300) { level = p.after(0.050, 0.066, 1.0 / 30, level) }
        assertEquals(3, level)
        val last = Detail.ALL.size - 1
        repeat(1000) { assertEquals(last, p.after(0.2, 0.2, 1.0 / 30, last)) }
    }
}
