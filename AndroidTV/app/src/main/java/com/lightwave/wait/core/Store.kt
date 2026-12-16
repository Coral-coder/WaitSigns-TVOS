package com.lightwave.wait.core

import java.io.File
import java.util.concurrent.CountDownLatch

/** Small saved values (settings, shows). On the TV this is the app's preferences. */
interface KeyValue {
    fun get(key: String): String?
    fun put(key: String, value: String?)
}

/** Saved values kept in memory only; used by the checks that run on a computer. */
class MemoryKeyValue : KeyValue {
    private val map = HashMap<String, String>()
    override fun get(key: String): String? = map[key]
    override fun put(key: String, value: String?) {
        if (value == null) map.remove(key) else map[key] = value
    }
}

/** The sign's settings and its list of shows, saved every time they change. */
class SettingsStore(private val kv: KeyValue) {
    var settings: AppSettings = load()
        set(value) {
            if (value != field) {
                field = value
                kv.put(SETTINGS_KEY, value.toJson(includePin = true).toString())
            }
        }

    var shows: List<ShowItem> = loadShows()
        set(value) {
            field = value
            kv.put(SHOWS_KEY, ShowItem.listToJson(value).toString())
        }

    init {
        // A first run makes a code; keep it, or the phone would be asked for a new one each launch.
        if (kv.get(SETTINGS_KEY) == null) kv.put(SETTINGS_KEY, settings.toJson(includePin = true).toString())
    }

    private fun load(): AppSettings {
        val text = kv.get(SETTINGS_KEY) ?: return AppSettings()
        return try { AppSettings.fromJson(text) } catch (e: Exception) { AppSettings() }
    }

    private fun loadShows(): List<ShowItem> {
        val text = kv.get(SHOWS_KEY) ?: return emptyList()
        return try { ShowItem.listFromJson(text) } catch (e: Exception) { emptyList() }
    }

    fun show(id: String): ShowItem? = shows.firstOrNull { it.id == id }

    fun updateShow(id: String, change: (ShowItem) -> ShowItem) {
        shows = shows.map { if (it.id == id) change(it) else it }
    }

    companion object {
        const val SETTINGS_KEY = "settings.v1"
        const val SHOWS_KEY = "shows.v1"
    }
}

/**
 * The day's waits on disk, one small file per day, so the iPhone, iPad and Mac apps can copy
 * them from the TV. Saved at most every 20 seconds, and when the app leaves the screen.
 */
class HistoryStore(private val dir: File) {
    private val history = History()
    private val dirty = HashSet<String>()
    private var lastSave = 0L
    /** Opens once the days on disk are read; until then nothing is recorded, saved or copied out. */
    private val ready = CountDownLatch(1)

    init {
        // Read on its own thread: a year of days takes a while, and the first screen must not wait for it.
        Thread({
            try { load() } catch (e: Exception) { } finally { ready.countDown() }
        }, "history").apply { isDaemon = true }.start()
    }

    private fun load() {
        dir.mkdirs()
        val cutoff = cutoff(System.currentTimeMillis())
        for (name in (dir.list() ?: emptyArray()).filter { it.endsWith(".json") }.sorted()) {
            val day = name.removeSuffix(".json")
            if (day < cutoff) {
                File(dir, name).delete()
                continue
            }
            val rec = try { DayRecord.fromJson(File(dir, name).readText()) } catch (e: Exception) { null }
            if (rec != null && rec.date == day) history.load(rec)
        }
    }

    private fun waitUntilRead(): Boolean = try {
        ready.await()
        true
    } catch (e: InterruptedException) {
        false
    }

    /** Called from the park data's own thread. */
    fun record(boards: List<ParkBoard>, now: Long) {
        if (!waitUntilRead()) return
        synchronized(this) {
            dirty.addAll(history.record(boards, now))
            if (now - lastSave >= SAVE_EVERY_MS) save(now)
        }
    }

    fun flush() {
        // Nothing can have been recorded before the days on disk were read.
        if (ready.count > 0L) return
        synchronized(this) { save(System.currentTimeMillis()) }
    }

    fun export(since: String): String {
        if (!waitUntilRead()) return "[]"
        return synchronized(this) { history.export(since) }
    }

    private fun save(now: Long) {
        lastSave = now
        val saved = ArrayList<String>()
        for (key in dirty) {
            val rec = history.days[key]
            if (rec == null) {
                saved.add(key)
                continue
            }
            try {
                val temp = File(dir, "$key.json.tmp")
                temp.writeText(rec.toJson().toString())
                val dest = File(dir, "$key.json")
                if (temp.renameTo(dest) || (dest.delete() && temp.renameTo(dest))) saved.add(key)
            } catch (e: Exception) {
                // Disk full or gone: the day stays in memory and is tried again at the next save.
            }
        }
        dirty.removeAll(saved.toSet())
        val cutoff = cutoff(now)
        for (old in history.days.keys.filter { it < cutoff }) {
            history.days.remove(old)
            File(dir, "$old.json").delete()
        }
    }

    companion object {
        const val SAVE_EVERY_MS = 20_000L

        /** Days before this one (yyyy-MM-dd) are dropped. */
        fun cutoff(now: Long): String =
            ParkData.dayString(now - History.KEEP_DAYS * 86_400_000L, java.util.TimeZone.getDefault())
    }
}
