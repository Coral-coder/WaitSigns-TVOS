package com.lightwave.wait.core

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** One page of the rotating sign. */
sealed class SignSlide {
    abstract val id: String
    /** The kind of screen in the settings; null for the yule log, which no setting names. */
    abstract val screen: SignScreen?

    object Welcome : SignSlide() {
        override val id = "welcome"
        override val screen = SignScreen.WELCOME
    }

    data class Waits(val parkId: String, val page: Int, val pages: Int) : SignSlide() {
        override val id get() = "waits-$parkId-$page"
        override val screen get() = SignScreen.WAITS
    }

    data class Greetings(val parkId: String, val page: Int, val pages: Int) : SignSlide() {
        override val id get() = "greet-$parkId-$page"
        override val screen get() = SignScreen.GREETINGS
    }

    data class ParkMap(val parkId: String) : SignSlide() {
        override val id get() = "map-$parkId"
        override val screen get() = SignScreen.MAP
    }

    object Hours : SignSlide() {
        override val id = "hours"
        override val screen = SignScreen.HOURS
    }

    object Countdown : SignSlide() {
        override val id = "countdown"
        override val screen = SignScreen.COUNTDOWN
    }

    data class Photo(val name: String) : SignSlide() {
        override val id get() = "photo-$name"
        override val screen get() = SignScreen.PHOTOS
    }

    /** Christmas Day only. */
    object YuleLog : SignSlide() {
        override val id = "yule-log"
        override val screen: SignScreen? = null
    }
}

/** Clock text for a park's own time zone. */
object ClockText {
    fun time(ms: Long, tz: TimeZone, use24: Boolean): String {
        val f = SimpleDateFormat(if (use24) "HH:mm" else "h:mm a", Locale.US)
        f.timeZone = tz
        return f.format(Date(ms))
    }

    /** "Wednesday, December 16" */
    fun longDate(ms: Long, tz: TimeZone): String {
        val f = SimpleDateFormat("EEEE, MMMM d", Locale.US)
        f.timeZone = tz
        return f.format(Date(ms))
    }

    /** "Wednesday, Dec 16" */
    fun shortDate(ms: Long, tz: TimeZone): String {
        val f = SimpleDateFormat("EEEE, MMM d", Locale.US)
        f.timeZone = tz
        return f.format(Date(ms))
    }

    fun ago(updated: Long?, now: Long): String? {
        if (updated == null) return null
        val mins = ((now - updated) / 60_000L).toInt()
        return if (mins < 1) "Updated just now" else "Updated $mins min ago"
    }

    fun span(h: ParkHoursEntry, tz: TimeZone, use24: Boolean): String {
        val o = h.opening
        val c = h.closing
        return when {
            o != null && c != null -> "${time(o, tz, use24)} – ${time(c, tz, use24)}"
            o != null -> "from ${time(o, tz, use24)}"
            else -> ""
        }
    }
}

/** What the sign shows and in which order. No drawing here, so it can be checked on any computer. */
object SignLogic {
    const val PER_PAGE = 9

    fun rides(board: ParkBoard, settings: AppSettings): List<RideWait> {
        var list = board.rides
        if (settings.hideClosed) list = list.filter { it.status == RideStatus.OPERATING }
        return if (settings.sortByWait) {
            list.sortedWith(
                compareByDescending<RideWait> { if (it.status == RideStatus.OPERATING) (it.wait ?: -1) else -2 }
                    .thenBy { it.name }
            )
        } else {
            list.sortedBy { it.name }
        }
    }

    fun greetings(board: ParkBoard): List<RideWait> =
        board.greetings.filter { it.status == RideStatus.OPERATING }.sortedByDescending { it.wait ?: 0 }

    fun pageOf(list: List<RideWait>, page: Int): List<RideWait> {
        val start = page * PER_PAGE
        if (start >= list.size) return emptyList()
        return list.subList(start, minOf(start + PER_PAGE, list.size))
    }

    fun pages(count: Int): Int = maxOf(1, (count + PER_PAGE - 1) / PER_PAGE)

    fun placedRides(board: ParkBoard, places: Map<String, GeoPoint>): Int =
        board.rides.count { places.containsKey(it.id) }

    fun buildSlides(
        settings: AppSettings,
        boards: List<ParkBoard>,
        places: Map<String, GeoPoint>,
        photos: List<String>,
        photoCursor: Int,
        now: Long,
        christmas: Boolean = false,
        logTurn: LogTurn = Christmas.LOG_TURN,
    ): List<SignSlide> {
        if (christmas && logTurn == LogTurn.PARKS_CLOSED && Christmas.allParksClosed(boards, now)) {
            return listOf(SignSlide.YuleLog)
        }
        val out = ArrayList<SignSlide>()
        for (screen in settings.screens) {
            when (screen) {
                SignScreen.WELCOME -> out.add(SignSlide.Welcome)
                SignScreen.WAITS -> for (b in boards) {
                    val n = pages(rides(b, settings).size)
                    for (p in 0 until n) out.add(SignSlide.Waits(b.id, p, n))
                }
                SignScreen.GREETINGS -> for (b in boards) {
                    val list = greetings(b)
                    if (list.isEmpty()) continue
                    val n = pages(list.size)
                    for (p in 0 until n) out.add(SignSlide.Greetings(b.id, p, n))
                }
                SignScreen.MAP -> for (b in boards) {
                    if (placedRides(b, places) >= 5) out.add(SignSlide.ParkMap(b.id))
                }
                SignScreen.HOURS -> if (boards.isNotEmpty()) out.add(SignSlide.Hours)
                SignScreen.COUNTDOWN -> {
                    val d = settings.countdownDate
                    if (d != null && d - now > -86_400_000L) out.add(SignSlide.Countdown)
                }
                SignScreen.PHOTOS -> if (photos.isNotEmpty()) {
                    out.add(SignSlide.Photo(photos[Math.floorMod(photoCursor, photos.size)]))
                }
            }
        }
        if (christmas && logTurn == LogTurn.ROTATION) out.add(SignSlide.YuleLog)
        return out
    }

    /** "Magic Kingdom opens at 9:00 AM" for the soonest park opening still ahead today. */
    fun nextOpening(boards: List<ParkBoard>, now: Long, use24: Boolean): String? {
        var best: ParkBoard? = null
        var bestOpen = Long.MAX_VALUE
        for (b in boards) {
            val open = b.mainHours?.opening ?: continue
            if (open > now && open < bestOpen) {
                best = b
                bestOpen = open
            }
        }
        val b = best ?: return null
        return "${b.name} opens at ${ClockText.time(bestOpen, b.timeZone, use24)}"
    }

    /** The moving line: the shortest live waits and the next show, for every park on the sign. */
    fun tickerLine(boards: List<ParkBoard>, use24: Boolean, now: Long): String {
        val parts = ArrayList<String>()
        for (b in boards) {
            val bits = ArrayList<String>()
            val short = b.rides.filter { it.status == RideStatus.OPERATING && it.wait != null }
                .sortedBy { it.wait ?: 0 }.take(3)
            if (short.isNotEmpty()) {
                bits.add("Short now: " + short.joinToString(", ") { "${it.name} ${it.wait ?: 0} min" })
            }
            val show = b.showsToday.filter { it.start > now }.minByOrNull { it.start }
            if (show != null) {
                bits.add("Next show: ${show.name} at ${ClockText.time(show.start, b.timeZone, use24)}")
            }
            if (bits.isNotEmpty()) parts.add("${b.name}  ·  " + bits.joinToString("  ·  "))
        }
        return parts.joinToString("      ✦      ")
    }

    /** Days, hours, minutes and seconds left until [target]; all zero once it has passed. */
    fun countdownParts(target: Long, now: Long): IntArray {
        val left = maxOf(0L, (target - now) / 1000L).toInt()
        return intArrayOf(left / 86_400, left % 86_400 / 3_600, left % 3_600 / 60, left % 60)
    }
}

/** The app's pseudo-random numbers, the same sequence as the Apple apps (star field, fireworks). */
class SeededRandom(seed: Long) {
    private var state: Long = (seed * -0x61c8864680b583ebL) or 1L

    fun next(): Double {
        state = state xor (state shl 13)
        state = state xor (state ushr 7)
        state = state xor (state shl 17)
        return java.lang.Long.remainderUnsigned(state, 1_000_000L) / 1_000_000.0
    }
}
