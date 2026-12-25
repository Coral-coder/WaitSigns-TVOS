package com.lightwave.wait.core

import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone

/**
 * Christmas Day on the sign. Nothing is saved and no setting is touched: every second the sign asks
 * whether it is December 25 on this TV, so the look comes on at midnight and is gone at the next one.
 */
object Christmas {
    /** December 25 by the TV's own date and time zone. */
    fun isOn(now: Long, zone: TimeZone = TimeZone.getDefault()): Boolean {
        val cal = GregorianCalendar(zone)
        cal.timeInMillis = now
        return cal.get(Calendar.MONTH) == Calendar.DECEMBER && cal.get(Calendar.DAY_OF_MONTH) == 25
    }

    /**
     * True once every park on the sign has closed for the day (or hasn't opened yet): the yule log then
     * fills the TV. It takes today's real hours to say so. Hours that are missing, half given or left
     * over from an earlier day count as open, so the waits keep showing. A ride running with a posted
     * wait counts as open too, which covers a park still going after midnight.
     */
    fun allParksClosed(boards: List<ParkBoard>, now: Long): Boolean =
        // A park with nothing listed is closed today only when the others do have their hours.
        boards.any { it.hoursToday.isNotEmpty() } && boards.all { b ->
            val read = b.scheduleUpdated
            read != null &&
                (now - read < 3_600_000L || ParkData.dayString(read, b.timeZone) == ParkData.dayString(now, b.timeZone)) &&
                b.hoursToday.all { h ->
                    val open = h.opening
                    val close = h.closing
                    open != null && close != null && (now < open || now >= close)
                } &&
                b.rides.none { it.status == RideStatus.OPERATING && it.wait != null }
        }
}
