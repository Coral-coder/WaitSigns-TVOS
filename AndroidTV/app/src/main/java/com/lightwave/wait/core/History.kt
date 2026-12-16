package com.lightwave.wait.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone

/** One day of observed waits for one ride (or one park's average), in 15-minute slots. */
class SeriesDay(
    /** Mean standby minutes x 10 per slot; -1 where nothing was seen. */
    val w: IntArray = IntArray(SLOTS) { -1 },
    /** How many readings went into each slot's mean. */
    val n: IntArray = IntArray(SLOTS),
) {
    fun add(minutes: Double, slot: Int) {
        if (slot < 0 || slot >= SLOTS) return
        val count = n[slot]
        val old = if (count > 0) w[slot] / 10.0 else 0.0
        val mean = (old * count + minutes) / (count + 1)
        w[slot] = Math.round(mean * 10).toInt()
        n[slot] = minOf(count + 1, 250)
    }

    /** Keeps, slot by slot, whichever copy saw more readings. */
    fun merge(other: SeriesDay) {
        for (i in 0 until SLOTS) {
            if (other.n[i] > n[i]) {
                w[i] = other.w[i]
                n[i] = other.n[i]
            }
        }
    }

    fun toJson(): JSONObject = JSONObject()
        .put("w", JSONArray().also { a -> w.forEach { a.put(it) } })
        .put("n", JSONArray().also { a -> n.forEach { a.put(it) } })

    companion object {
        const val SLOTS = 96

        fun fromJson(o: JSONObject): SeriesDay? {
            val w = o.optJSONArray("w") ?: return null
            val n = o.optJSONArray("n") ?: return null
            if (w.length() != SLOTS || n.length() != SLOTS) return null
            return SeriesDay(IntArray(SLOTS) { w.optInt(it, -1) }, IntArray(SLOTS) { n.optInt(it, 0) })
        }
    }
}

/** Everything recorded on one park-local calendar day. Same JSON as the Apple apps keep. */
class DayRecord(
    val date: String,
    /** 1 = Sunday ... 7 = Saturday. */
    val weekday: Int,
    val series: MutableMap<String, SeriesDay> = HashMap(),
    val names: MutableMap<String, String> = HashMap(),
    /** Ride id -> park id. */
    val parkOf: MutableMap<String, String> = HashMap(),
) {
    fun toJson(): JSONObject {
        val s = JSONObject()
        for ((k, v) in series) s.put(k, v.toJson())
        val nm = JSONObject()
        for ((k, v) in names) nm.put(k, v)
        val po = JSONObject()
        for ((k, v) in parkOf) po.put(k, v)
        return JSONObject().put("date", date).put("weekday", weekday)
            .put("series", s).put("names", nm).put("parkOf", po)
    }

    companion object {
        fun fromJson(text: String): DayRecord? = try {
            val o = JSONObject(text)
            val date = o.opt("date") as? String
            if (date == null || date.length != 10) null else {
                val rec = DayRecord(date, o.optInt("weekday", 1))
                o.optJSONObject("series")?.let { s ->
                    for (k in s.keys()) s.optJSONObject(k)?.let { SeriesDay.fromJson(it) }?.let { rec.series[k] = it }
                }
                o.optJSONObject("names")?.let { m -> for (k in m.keys()) (m.opt(k) as? String)?.let { rec.names[k] = it } }
                o.optJSONObject("parkOf")?.let { m -> for (k in m.keys()) (m.opt(k) as? String)?.let { rec.parkOf[k] = it } }
                rec
            }
        } catch (e: Exception) {
            null
        }
    }
}

/**
 * Live waits recorded every time the app reads them. The TV stays on, so it records all day; the
 * iPhone, iPad and Mac apps copy this history over the home network.
 */
class History {
    val days = HashMap<String, DayRecord>()

    /**
     * Adds one reading of every operating ride, and each park's average across its rides.
     * Returns the days that changed.
     */
    fun record(boards: List<ParkBoard>, now: Long): Set<String> {
        val dirty = HashSet<String>()
        for (board in boards) {
            val at = board.liveUpdated ?: continue
            if (now - at >= 600_000L) continue
            val tz = board.timeZone
            val key = ParkData.dayString(at, tz)
            val (slot, weekday) = slotAndWeekday(at, tz)
            val rec = days[key] ?: DayRecord(key, weekday)
            val waits = ArrayList<Double>()
            for (ride in board.rides) {
                if (ride.status != RideStatus.OPERATING) continue
                val w = ride.wait ?: continue
                rec.series.getOrPut(ride.id) { SeriesDay() }.add(w.toDouble(), slot)
                rec.names[ride.id] = ride.name
                rec.parkOf[ride.id] = board.id
                waits.add(w.toDouble())
            }
            if (waits.size >= 3) {
                val pk = parkKey(board.id)
                rec.series.getOrPut(pk) { SeriesDay() }.add(waits.sum() / waits.size, slot)
                rec.names[pk] = board.name
                rec.parkOf[pk] = board.id
            }
            if (waits.isNotEmpty()) {
                days[key] = rec
                dirty.add(key)
            }
        }
        return dirty
    }

    /** Adds a day read from disk. */
    fun load(rec: DayRecord) {
        val mine = days[rec.date]
        if (mine == null) {
            days[rec.date] = rec
            return
        }
        for ((id, s) in rec.series) mine.series.getOrPut(id) { SeriesDay() }.merge(s)
        for ((k, v) in rec.names) if (k !in mine.names) mine.names[k] = v
        for ((k, v) in rec.parkOf) if (k !in mine.parkOf) mine.parkOf[k] = v
    }

    /** Days on or after [since] (yyyy-MM-dd), oldest first, as a JSON array for another device. */
    fun export(since: String): String {
        val list = days.values.filter { it.date >= since }.sortedBy { it.date }
        return JSONArray().also { a -> list.forEach { a.put(it.toJson()) } }.toString()
    }

    companion object {
        const val KEEP_DAYS = 400

        fun parkKey(parkId: String): String = "park:$parkId"

        /** Slot (0-95) and weekday (1 = Sunday) of a moment in the park's own time. */
        fun slotAndWeekday(ms: Long, tz: TimeZone): Pair<Int, Int> {
            val cal = GregorianCalendar(tz)
            cal.timeInMillis = ms
            val slot = (cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)) / 15
            return Pair(slot, cal.get(Calendar.DAY_OF_WEEK))
        }
    }
}
