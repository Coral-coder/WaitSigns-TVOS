package com.lightwave.wait.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone

// Park data from ThemeParks.wiki (https://api.themeparks.wiki/v1), turned into what the sign shows.
// Every field is read leniently, so one odd entry never drops a park.

data class ParkRef(val id: String, val name: String)

data class Destination(val id: String, val name: String, val slug: String?, val parks: List<ParkRef>)

enum class RideStatus(val label: String) {
    OPERATING("Open"),
    DOWN("Down"),
    CLOSED("Closed"),
    REFURBISHMENT("Refurb"),
    UNKNOWN("—");

    companion object {
        fun of(raw: String?): RideStatus = when (raw) {
            "OPERATING" -> OPERATING
            "DOWN" -> DOWN
            "CLOSED" -> CLOSED
            "REFURBISHMENT" -> REFURBISHMENT
            else -> UNKNOWN
        }
    }
}

data class RideWait(
    val id: String,
    val name: String,
    val status: RideStatus,
    /** Standby minutes; null when the park reports none. */
    val wait: Int?,
    val singleRider: Int?,
    /** Boarding group / virtual queue text, when the ride uses one instead of standby. */
    val note: String?,
)

data class ParkHoursEntry(val type: String, val label: String, val opening: Long?, val closing: Long?)

data class ShowTimeEntry(val name: String, val start: Long)

data class GeoPoint(val latitude: Double, val longitude: Double)

/** Everything the sign shows for one park. */
data class ParkBoard(
    val id: String,
    val name: String,
    val timeZoneId: String,
    val rides: List<RideWait> = emptyList(),
    val greetings: List<RideWait> = emptyList(),
    val hoursToday: List<ParkHoursEntry> = emptyList(),
    val showsToday: List<ShowTimeEntry> = emptyList(),
    val liveUpdated: Long? = null,
    val scheduleUpdated: Long? = null,
    val error: String? = null,
) {
    val timeZone: TimeZone get() = TimeZone.getTimeZone(timeZoneId)
    val mainHours: ParkHoursEntry? get() = hoursToday.firstOrNull { it.type == "OPERATING" }
}

object ParkData {
    const val BASE = "https://api.themeparks.wiki/v1"

    /** The destination picked when no parks are chosen yet. */
    const val DEFAULT_DESTINATION_SLUG = "waltdisneyworldresort"

    private fun objects(a: JSONArray?): List<JSONObject> =
        if (a == null) emptyList() else (0 until a.length()).mapNotNull { a.opt(it) as? JSONObject }

    /** The destination list, sorted by name. Throws when the reply isn't the expected JSON. */
    fun destinations(text: String): List<Destination> {
        val list = JSONObject(text).getJSONArray("destinations")
        return objects(list).mapNotNull { d ->
            val id = J.optString(d, "id") ?: return@mapNotNull null
            val name = J.optString(d, "name") ?: return@mapNotNull null
            val parks = objects(J.optArray(d, "parks")).mapNotNull { p ->
                val pid = J.optString(p, "id") ?: return@mapNotNull null
                val pname = J.optString(p, "name") ?: return@mapNotNull null
                ParkRef(pid, pname)
            }
            Destination(id, name, J.optString(d, "slug"), parks)
        }.sortedBy { it.name }
    }

    /** The parks shown: the chosen ids, or the default destination's parks. */
    fun resolvedParkIds(chosen: List<String>, destinations: List<Destination>): List<String> {
        if (chosen.isNotEmpty()) return chosen
        val dest = destinations.firstOrNull { it.slug == DEFAULT_DESTINATION_SLUG }
            ?: destinations.firstOrNull { it.name.contains("Walt Disney World", ignoreCase = true) }
        return dest?.parks?.map { it.id } ?: emptyList()
    }

    /** Names Disney uses for character greetings. ThemeParks.wiki lists them as attractions. */
    fun isGreeting(name: String): Boolean {
        val n = name.lowercase(Locale.US)
        return n.startsWith("meet ") || n.contains(" meet ") || n.contains("meet-and-greet") ||
            n.contains("meet & greet") || n.contains("character greeting")
    }

    private fun minutes(queue: JSONObject?, key: String): Int? =
        J.optNumber(J.optObject(queue, key), "waitTime")?.let { Math.round(it).toInt() }

    /** A park's live reply (already parsed) applied to its board. */
    fun applyLive(board: ParkBoard, live: JSONObject, now: Long): ParkBoard {
        val rides = ArrayList<RideWait>()
        val greetings = ArrayList<RideWait>()
        val shows = ArrayList<ShowTimeEntry>()
        for (item in objects(J.optArray(live, "liveData"))) {
            val id = J.optString(item, "id") ?: continue
            val name = J.optString(item, "name") ?: ""
            when (J.optString(item, "entityType") ?: "") {
                "SHOW" -> for (st in objects(J.optArray(item, "showtimes"))) {
                    val start = J.optString(st, "startTime")?.let { Iso.parse(it) } ?: continue
                    if (start > now - 15 * 60_000L) shows.add(ShowTimeEntry(name, start))
                }
                "ATTRACTION" -> {
                    val queue = J.optObject(item, "queue")
                    var note: String? = null
                    val group = J.optObject(queue, "BOARDING_GROUP")
                    if (group != null) {
                        val a = J.optNumber(group, "currentGroupStart")
                        val b = J.optNumber(group, "currentGroupEnd")
                        val status = J.optString(group, "allocationStatus")
                        if (a != null && b != null) {
                            note = "Groups ${a.toInt()}–${b.toInt()}"
                        } else if (status != null) {
                            note = "Virtual queue: ${status.lowercase(Locale.US)}"
                        }
                    }
                    val entry = RideWait(
                        id = id,
                        name = name.trim(),
                        status = RideStatus.of(J.optString(item, "status")),
                        wait = minutes(queue, "STANDBY"),
                        singleRider = minutes(queue, "SINGLE_RIDER"),
                        note = note,
                    )
                    if (isGreeting(name)) greetings.add(entry) else rides.add(entry)
                }
            }
        }
        return board.copy(
            rides = rides,
            greetings = greetings,
            showsToday = shows.sortedBy { it.start },
            liveUpdated = now,
        )
    }

    /** "yyyy-MM-dd" for a moment in a time zone. */
    fun dayString(ms: Long, tz: TimeZone): String {
        val cal = GregorianCalendar(tz)
        cal.timeInMillis = ms
        return String.format(
            Locale.US, "%04d-%02d-%02d",
            cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1, cal.get(Calendar.DAY_OF_MONTH)
        )
    }

    private fun hoursLabel(entry: JSONObject, type: String): String {
        val d = J.optString(entry, "description")
        if (!d.isNullOrEmpty()) return d
        return when (type) {
            "OPERATING" -> "Park hours"
            "EXTRA_HOURS" -> "Extra hours"
            "TICKETED_EVENT" -> "Special event"
            "PRIVATE_EVENT" -> "Private event"
            else -> {
                // "SOME_TYPE" reads as "Some_Type", the way the Apple app shows unknown kinds.
                val out = StringBuilder()
                var startOfWord = true
                for (ch in type.lowercase(Locale.US)) {
                    out.append(if (startOfWord && ch.isLetter()) ch.uppercaseChar() else ch)
                    startOfWord = !ch.isLetterOrDigit()
                }
                out.toString()
            }
        }
    }

    /** A park's schedule reply applied to its board: today's entries in the park's own time. */
    fun applySchedule(board: ParkBoard, schedule: JSONObject, now: Long): ParkBoard {
        val today = dayString(now, board.timeZone)
        val hours = objects(J.optArray(schedule, "schedule")).mapNotNull { e ->
            val date = J.optString(e, "date") ?: return@mapNotNull null
            val type = J.optString(e, "type") ?: return@mapNotNull null
            if (date != today) return@mapNotNull null
            ParkHoursEntry(
                type = type,
                label = hoursLabel(e, type),
                opening = J.optString(e, "openingTime")?.let { Iso.parse(it) },
                closing = J.optString(e, "closingTime")?.let { Iso.parse(it) },
            )
        }.sortedBy { it.opening ?: Long.MAX_VALUE }
        return board.copy(hoursToday = hours, scheduleUpdated = now)
    }

    /** Where each ride and show stands, from a park's entity list. */
    fun places(children: JSONObject): Map<String, GeoPoint> {
        val out = HashMap<String, GeoPoint>()
        for (c in objects(J.optArray(children, "children"))) {
            val id = J.optString(c, "id") ?: continue
            val loc = J.optObject(c, "location") ?: continue
            val lat = J.optNumber(loc, "latitude") ?: continue
            val lon = J.optNumber(loc, "longitude") ?: continue
            out[id] = GeoPoint(lat, lon)
        }
        return out
    }
}
