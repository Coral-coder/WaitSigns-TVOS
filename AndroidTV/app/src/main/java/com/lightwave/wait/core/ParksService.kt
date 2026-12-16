package com.lightwave.wait.core

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.TimeZone
import java.util.concurrent.Callable
import java.util.concurrent.Executors

/**
 * Live park data from ThemeParks.wiki (https://api.themeparks.wiki), read straight from the TV.
 * A worker thread does the reading; what it finds is handed to the screen through [onChange].
 */
class ParksService(
    /** Reads one address under the data service and returns the reply's text. */
    private val fetch: (String) -> String = ::httpGet,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    @Volatile var destinations: List<Destination> = emptyList()
        private set
    @Volatile var boards: List<ParkBoard> = emptyList()
        private set
    @Volatile var lastError: String? = null
        private set
    /** Where each ride is, by ride id. */
    @Volatile var places: Map<String, GeoPoint> = emptyMap()
        private set

    /** Called on the worker thread after every refresh, with the boards as they now stand. */
    var onRefreshed: ((List<ParkBoard>) -> Unit)? = null
    /** Called on the worker thread whenever something the screen shows has changed. */
    var onChange: (() -> Unit)? = null

    private val lock = Object()
    private var chosen: List<String> = emptyList()
    private var kicked = false
    private var closed = false
    private var active = true
    private var thread: Thread? = null

    // Only the worker thread touches these.
    private var parkIds: List<String>? = null
    private var lastSchedule = 0L
    private var lastPlaces = 0L
    private val pool = Executors.newFixedThreadPool(4)

    val allParks: List<Pair<ParkRef, String>>
        get() = destinations.flatMap { d -> d.parks.map { Pair(it, d.name) } }

    fun resolvedParkIds(chosen: List<String>): List<String> = ParkData.resolvedParkIds(chosen, destinations)

    fun parkName(id: String): String {
        for (d in destinations) d.parks.firstOrNull { it.id == id }?.let { return it.name }
        return boards.firstOrNull { it.id == id }?.name ?: "Park"
    }

    /** Starts (or restarts) the loop for these park ids; empty means the default parks. */
    fun start(chosen: List<String>) {
        synchronized(lock) {
            this.chosen = chosen
            kicked = true
            lock.notifyAll()
            if (thread == null && !closed) {
                thread = Thread({ loop() }, "parks").also {
                    it.isDaemon = true
                    it.start()
                }
            }
        }
    }

    fun refreshNow() {
        synchronized(lock) {
            kicked = true
            lock.notifyAll()
        }
    }

    /** Off while the app is out of sight, so nothing is fetched for a screen nobody sees. */
    fun setActive(on: Boolean) {
        synchronized(lock) {
            if (on && !active) kicked = true
            active = on
            lock.notifyAll()
        }
    }

    fun close() {
        synchronized(lock) {
            closed = true
            lock.notifyAll()
        }
        pool.shutdownNow()
    }

    private fun loop() {
        while (true) {
            val ids = synchronized(lock) {
                while (!active && !closed) {
                    try { lock.wait() } catch (e: InterruptedException) { return }
                }
                if (closed) return
                kicked = false
                chosen
            }
            try {
                cycle(ids)
            } catch (e: Exception) {
                // One bad pass must not end the loop; the next pass starts clean.
            }
            synchronized(lock) {
                if (closed) return
                if (!kicked) {
                    // Data on the service moves every few minutes; three is plenty and gentle on it.
                    val wait = if (boards.isEmpty()) 30_000L else 180_000L
                    try { lock.wait(wait) } catch (e: InterruptedException) { return }
                }
            }
        }
    }

    /** One pass: the park list if it's still missing, then every park's live data. */
    fun cycle(chosen: List<String>) {
        if (destinations.isEmpty()) loadDestinations()
        val ids = resolvedParkIds(chosen)
        if (ids != parkIds) {
            parkIds = ids
            val old = boards.associateBy { it.id }
            boards = ids.map { id -> old[id] ?: ParkBoard(id, parkName(id), TimeZone.getDefault().id) }
            lastSchedule = 0L
            lastPlaces = 0L
            onChange?.invoke()
        }
        refresh()
    }

    private fun loadDestinations() {
        try {
            destinations = ParkData.destinations(fetch("destinations"))
            lastError = null
        } catch (e: Exception) {
            lastError = "Couldn't reach the park data service (${describe(e)})"
        }
        onChange?.invoke()
    }

    private class Fetched(val id: String, val live: JSONObject?, val schedule: JSONObject?, val problem: String?)

    private fun refresh() {
        val current = boards
        if (current.isEmpty()) return
        val needSchedule = clock() - lastSchedule > 30 * 60_000L
        val jobs = current.map { board ->
            Callable {
                var live: JSONObject? = null
                var schedule: JSONObject? = null
                var problem: String? = null
                try {
                    live = JSONObject(fetch("entity/${board.id}/live"))
                } catch (e: Exception) {
                    problem = describe(e)
                }
                if (needSchedule) {
                    try {
                        schedule = JSONObject(fetch("entity/${board.id}/schedule"))
                    } catch (e: Exception) {
                        problem = problem ?: describe(e)
                    }
                }
                Fetched(board.id, live, schedule, problem)
            }
        }
        val results = pool.invokeAll(jobs).map { it.get() }.associateBy { it.id }
        val now = clock()
        val updated = current.map { board ->
            val r = results[board.id] ?: return@map board
            val zone = Iso.zone(J.optString(r.live, "timezone") ?: J.optString(r.schedule, "timezone"))
            var next = board.copy(
                name = J.optString(r.live, "name") ?: parkName(board.id),
                timeZoneId = zone?.id ?: board.timeZoneId,
                error = r.problem,
            )
            if (r.live != null) next = ParkData.applyLive(next, r.live, now)
            if (r.schedule != null) next = ParkData.applySchedule(next, r.schedule, now)
            next
        }
        // The park list may have been swapped while this pass was reading; keep only what still fits.
        if (boards.map { it.id } == updated.map { it.id }) boards = updated
        if (needSchedule && updated.any { it.scheduleUpdated != null }) lastSchedule = now
        if (now - lastPlaces > 24 * 3_600_000L) loadPlaces(updated.map { it.id })
        onRefreshed?.invoke(boards)
        onChange?.invoke()
    }

    private fun loadPlaces(ids: List<String>) {
        if (ids.isEmpty()) return
        val found = HashMap<String, GeoPoint>()
        var missed = false
        for (id in ids) {
            try {
                found.putAll(ParkData.places(JSONObject(fetch("entity/$id/children"))))
            } catch (e: Exception) {
                missed = true
            }
        }
        if (found.isNotEmpty()) places = places + found
        // Asked again on the next pass only when a park didn't answer; parks that list no places wait a day.
        if (found.isNotEmpty() || !missed) lastPlaces = clock()
    }

    companion object {
        fun describe(e: Throwable): String {
            val text = e.message?.trim()
            return if (text.isNullOrEmpty()) e.javaClass.simpleName else text
        }

        /** Plain HTTPS GET with a 20 second limit and no cache. Anything but 200 is an error. */
        fun httpGet(path: String): String {
            val conn = URL(ParkData.BASE + "/" + path).openConnection() as HttpURLConnection
            try {
                conn.connectTimeout = 20_000
                conn.readTimeout = 20_000
                conn.useCaches = false
                conn.setRequestProperty("Accept", "application/json")
                val code = conn.responseCode
                if (code != 200) throw java.io.IOException("the service answered $code")
                val out = ByteArrayOutputStream()
                conn.inputStream.use { it.copyTo(out) }
                return out.toString("UTF-8")
            } finally {
                conn.disconnect()
            }
        }
    }
}
