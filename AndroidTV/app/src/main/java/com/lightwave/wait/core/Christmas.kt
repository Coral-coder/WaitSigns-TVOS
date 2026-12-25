package com.lightwave.wait.core

import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone

/** When the yule log is on screen, on Christmas Day. */
enum class LogTurn {
    /** One turn in every round of the sign's screens. */
    ROTATION,
    /** On its own while every park on the sign is closed; the sign as usual while any is open. */
    PARKS_CLOSED,
}

/**
 * Christmas Day on the sign. Nothing is saved and no setting is touched: every second the sign asks
 * whether it is December 25 on this TV, so the look comes on at midnight and is gone at the next one.
 */
object Christmas {
    val LOG_TURN = LogTurn.ROTATION

    /** December 25 by the TV's own date and time zone. */
    fun isOn(now: Long, zone: TimeZone = TimeZone.getDefault()): Boolean {
        val cal = GregorianCalendar(zone)
        cal.timeInMillis = now
        return cal.get(Calendar.MONTH) == Calendar.DECEMBER && cal.get(Calendar.DAY_OF_MONTH) == 25
    }

    /**
     * True when every park on the sign has its hours for today and none is open: outside all of
     * today's hours (special events too), and no ride is running with a posted wait, which covers a
     * park still open after midnight. Hours that haven't loaded count as open, so waits keep showing.
     */
    fun allParksClosed(boards: List<ParkBoard>, now: Long): Boolean =
        boards.isNotEmpty() && boards.all { b ->
            b.scheduleUpdated != null &&
                b.hoursToday.none { h ->
                    val open = h.opening
                    val close = h.closing
                    open != null && now >= open && (close == null || now < close)
                } &&
                b.rides.none { it.status == RideStatus.OPERATING && it.wait != null }
        }
}
