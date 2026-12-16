package com.lightwave.wait.core

import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone

/** ISO 8601 dates, read and written without java.time so old Android versions work too. */
object Iso {
    private val pattern = Regex(
        """^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d{1,9}))?)?)?(Z|z|[+-]\d{2}(?::?\d{2})?)?$"""
    )

    /**
     * Epoch milliseconds for a date-time with an offset or Z (fractional seconds allowed), or for
     * a zoneless "yyyy-MM-ddTHH:mm" / "yyyy-MM-dd", which is read in [local] time.
     */
    fun parse(text: String, local: TimeZone = TimeZone.getDefault()): Long? {
        val m = pattern.matchEntire(text.trim()) ?: return null
        val g = m.groupValues
        val year = g[1].toInt()
        val month = g[2].toInt()
        val day = g[3].toInt()
        val hasTime = g[4].isNotEmpty()
        val hour = if (hasTime) g[4].toInt() else 0
        val minute = if (hasTime) g[5].toInt() else 0
        val second = if (g[6].isNotEmpty()) g[6].toInt() else 0
        val millis = if (g[7].isNotEmpty()) (g[7] + "000").substring(0, 3).toInt() else 0
        if (month !in 1..12 || day !in 1..31 || hour > 24 || minute > 59 || second > 60) return null
        val zone = g[8]
        if (zone.isEmpty()) {
            val cal = GregorianCalendar(local)
            cal.clear()
            cal.set(year, month - 1, day, hour, minute, second)
            cal.set(Calendar.MILLISECOND, millis)
            return cal.timeInMillis
        }
        if (!hasTime) return null
        var offsetMinutes = 0
        if (zone != "Z" && zone != "z") {
            val sign = if (zone[0] == '-') -1 else 1
            val digits = zone.substring(1).replace(":", "")
            val oh = digits.substring(0, 2).toInt()
            val om = if (digits.length >= 4) digits.substring(2, 4).toInt() else 0
            offsetMinutes = sign * (oh * 60 + om)
        }
        val days = daysFromCivil(year, month, day)
        return days * 86_400_000L + hour * 3_600_000L + minute * 60_000L + second * 1000L + millis -
            offsetMinutes * 60_000L
    }

    /** "yyyy-MM-ddTHH:mm:ssZ" in UTC, the way the Apple apps write dates. */
    fun formatUtc(ms: Long): String {
        val cal = GregorianCalendar(TimeZone.getTimeZone("UTC"))
        cal.timeInMillis = ms
        return String.format(
            java.util.Locale.US, "%04d-%02d-%02dT%02d:%02d:%02dZ",
            cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1, cal.get(Calendar.DAY_OF_MONTH),
            cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE), cal.get(Calendar.SECOND)
        )
    }

    /** Days since 1970-01-01 for a calendar date (proleptic Gregorian). */
    fun daysFromCivil(year: Int, month: Int, day: Int): Long {
        val y = if (month <= 2) year - 1 else year
        val era = (if (y >= 0) y else y - 399) / 400
        val yoe = y - era * 400
        val doy = (153 * (month + (if (month > 2) -3 else 9)) + 2) / 5 + day - 1
        val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097L + doe - 719_468L
    }

    /** A time zone by its id, or null when the id is unknown. */
    fun zone(id: String?): TimeZone? {
        if (id.isNullOrEmpty()) return null
        val tz = TimeZone.getTimeZone(id)
        return if (tz.id == id) tz else null
    }
}
