package com.lightwave.wait

import com.lightwave.wait.core.AppSettings
import com.lightwave.wait.core.Christmas
import com.lightwave.wait.core.FireSim
import com.lightwave.wait.core.Iso
import com.lightwave.wait.core.LogTurn
import com.lightwave.wait.core.ParkBoard
import com.lightwave.wait.core.ParkHoursEntry
import com.lightwave.wait.core.RideStatus
import com.lightwave.wait.core.RideWait
import com.lightwave.wait.core.SignLogic
import com.lightwave.wait.core.SignScreen
import com.lightwave.wait.core.SignSlide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.TimeZone

class ChristmasTest {
    private val ny = TimeZone.getTimeZone("America/New_York")
    private fun at(text: String) = Iso.parse(text)!!

    @Test fun onlyDecember25InTheTvsOwnZone() {
        assertFalse(Christmas.isOn(at("2026-12-24T23:59:59.999-05:00"), ny))
        assertTrue(Christmas.isOn(at("2026-12-25T00:00:00-05:00"), ny))
        assertTrue(Christmas.isOn(at("2026-12-25T23:59:59.999-05:00"), ny))
        assertFalse(Christmas.isOn(at("2026-12-26T00:00:00-05:00"), ny))
        // The same moment is already Christmas in Tokyo and not yet in New York.
        val eve = at("2026-12-24T18:00:00-05:00")
        assertTrue(Christmas.isOn(eve, TimeZone.getTimeZone("Asia/Tokyo")))
        assertFalse(Christmas.isOn(eve, ny))
        // Every year, and no other 25th.
        assertTrue(Christmas.isOn(at("2027-12-25T12:00:00-05:00"), ny))
        for (m in 1..11) assertFalse(Christmas.isOn(at(String.format("2027-%02d-25T12:00:00-05:00", m)), ny))
    }

    private fun ride(wait: Int?, status: RideStatus = RideStatus.OPERATING) = RideWait("r", "Ride", status, wait, null, null)
    private fun board(rides: List<RideWait>, scheduled: Boolean = true) = ParkBoard(
        "p", "Park", "America/New_York", rides = rides,
        hoursToday = if (scheduled) listOf(
            ParkHoursEntry("OPERATING", "Park hours", at("2026-12-25T08:00:00-05:00"), at("2026-12-25T23:00:00-05:00")),
        ) else emptyList(),
        scheduleUpdated = if (scheduled) 1L else null,
    )

    @Test fun logTakesOneTurnAndLeavesNoTrace() {
        val s = AppSettings(screens = listOf(SignScreen.WELCOME, SignScreen.WAITS), pin = "1234")
        val boards = listOf(board(listOf(ride(20))))
        val now = at("2026-12-25T12:00:00-05:00")
        val plain = SignLogic.buildSlides(s, boards, emptyMap(), emptyList(), 0, now)
        val festive = SignLogic.buildSlides(s, boards, emptyMap(), emptyList(), 0, now, christmas = true, logTurn = LogTurn.ROTATION)
        assertEquals(plain + SignSlide.YuleLog, festive)
        assertFalse(plain.contains(SignSlide.YuleLog))
        // Nothing of it reaches the settings the phone page and the TV save.
        assertFalse(s.toJson(includePin = true).toString().contains("yule"))
        assertTrue(SignScreen.values().none { it == SignSlide.YuleLog.screen })
    }

    @Test fun logFillsTheTvOnlyWhileEveryParkIsClosed() {
        val s = AppSettings(screens = listOf(SignScreen.WAITS), pin = "1234")
        fun log(now: String, boards: List<ParkBoard>) =
            SignLogic.buildSlides(s, boards, emptyMap(), emptyList(), 0, at(now), christmas = true, logTurn = LogTurn.PARKS_CLOSED) ==
                listOf(SignSlide.YuleLog)
        val shut = listOf(board(listOf(ride(null, RideStatus.CLOSED))))
        val open = listOf(board(listOf(ride(20))))
        assertTrue(log("2026-12-25T06:00:00-05:00", shut))
        assertFalse(log("2026-12-25T08:00:00-05:00", shut))
        assertFalse(log("2026-12-25T22:59:59-05:00", open))
        assertTrue(log("2026-12-25T23:00:00-05:00", shut))
        // Still running past midnight on the day before's hours.
        assertFalse(log("2026-12-25T00:30:00-05:00", open))
        // One open park is enough to keep the waits up; so are hours that haven't loaded.
        assertFalse(log("2026-12-25T06:00:00-05:00", shut + open))
        assertFalse(log("2026-12-25T06:00:00-05:00", listOf(board(emptyList(), scheduled = false))))
        assertFalse(log("2026-12-25T06:00:00-05:00", emptyList()))
    }

    @Test fun fireKeepsBurningAndNeverBreaks() {
        val sim = FireSim(7)
        val out = IntArray(FireSim.OUT_W * FireSim.OUT_H)
        for (i in 0 until 90) sim.step()
        // Twenty minutes of fire: always some, never the whole screen.
        for (i in 0 until 1200) {
            for (k in 0 until 30) sim.step()
            sim.paint(out)
            val lit = out.count { (it and 0xFFFFFF) > 0x400000 } / out.size.toFloat()
            assertTrue("lit $lit at $i", lit > 0.01f && lit < 0.75f)
            assertTrue(sim.strength in 0f..1f)
        }
    }
}
