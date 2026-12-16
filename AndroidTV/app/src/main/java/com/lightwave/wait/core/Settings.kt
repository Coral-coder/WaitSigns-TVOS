package com.lightwave.wait.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import java.util.UUID

/** One of the screens the sign cycles through. Same names as the Apple TV app. */
enum class SignScreen(val raw: String, val title: String) {
    WELCOME("welcome", "Welcome"),
    WAITS("waits", "Ride waits"),
    GREETINGS("greetings", "Character greetings"),
    MAP("map", "Park map"),
    HOURS("hours", "Park hours"),
    COUNTDOWN("countdown", "Countdown"),
    PHOTOS("photos", "Photos");

    companion object {
        fun from(raw: String?): SignScreen? = values().firstOrNull { it.raw == raw }
    }
}

/** Strict readers for JSON a phone posts: a missing or null key is fine, a wrong type is not. */
internal object J {
    class Bad(what: String) : IllegalArgumentException(what)

    private fun raw(o: JSONObject, key: String): Any? =
        if (!o.has(key) || o.isNull(key)) null else o.get(key)

    fun string(o: JSONObject, key: String): String? {
        val v = raw(o, key) ?: return null
        return v as? String ?: throw Bad(key)
    }

    fun bool(o: JSONObject, key: String): Boolean? {
        val v = raw(o, key) ?: return null
        return v as? Boolean ?: throw Bad(key)
    }

    fun number(o: JSONObject, key: String): Double? {
        val v = raw(o, key) ?: return null
        return (v as? Number)?.toDouble() ?: throw Bad(key)
    }

    fun array(o: JSONObject, key: String): JSONArray? {
        val v = raw(o, key) ?: return null
        return v as? JSONArray ?: throw Bad(key)
    }

    fun strings(o: JSONObject, key: String): List<String>? {
        val a = array(o, key) ?: return null
        return (0 until a.length()).map { a.get(it) as? String ?: throw Bad(key) }
    }

    // Lenient readers for park data: anything odd reads as missing.
    fun optString(o: JSONObject?, key: String): String? = o?.opt(key) as? String
    fun optNumber(o: JSONObject?, key: String): Double? = (o?.opt(key) as? Number)?.toDouble()
    fun optObject(o: JSONObject?, key: String): JSONObject? = o?.opt(key) as? JSONObject
    fun optArray(o: JSONObject?, key: String): JSONArray? = o?.opt(key) as? JSONArray
}

/** Ids are kept the way the Apple apps write them: upper-case UUID text. */
fun newId(): String = UUID.randomUUID().toString().uppercase(Locale.US)

/**
 * A video stream link: HLS or a direct MP4/MOV address plays in the app; a YouTube link opens in
 * the YouTube app.
 */
data class StreamLink(val id: String, val name: String, val url: String) {
    val isYouTube: Boolean get() = youTubeWatchUrl != null

    /** The link as a plain YouTube address, or null when it isn't a YouTube link. */
    val youTubeWatchUrl: String?
        get() {
            val m = urlParts.find(url.trim()) ?: return null
            val host = m.groupValues[1].lowercase(Locale.US)
            val path = m.groupValues[2]
            val query = m.groupValues[3]
            if (host == "youtu.be") {
                val id = path.trim('/')
                if (id.isEmpty()) return null
                return "https://www.youtube.com/watch?v=$id"
            }
            if (host != "youtube.com" && !host.endsWith(".youtube.com")) return null
            val v = query.split('&').firstOrNull { it.startsWith("v=") }
            return "https://www.youtube.com" + path + (if (v != null) "?$v" else "")
        }

    fun toJson(): JSONObject = JSONObject().put("id", id).put("name", name).put("url", url)

    companion object {
        private val urlParts = Regex("""^(?:[A-Za-z][A-Za-z0-9+.\-]*:)?//(?:[^/?#@]*@)?([^/?#:]+)(?::\d*)?([^?#]*)(?:\?([^#]*))?""")

        fun fromJson(o: JSONObject): StreamLink = StreamLink(
            id = (J.string(o, "id") ?: throw J.Bad("id")).uppercase(Locale.US),
            name = J.string(o, "name") ?: throw J.Bad("name"),
            url = J.string(o, "url") ?: throw J.Bad("url"),
        )
    }
}

/**
 * A recorded show: a video sent to the TV, plus an optional Magic Maker capture log that is
 * replayed to the transmitter in step with the video.
 */
data class ShowItem(
    val id: String,
    val name: String,
    val videoFile: String? = null,
    val cueFile: String? = null,
    /** Seconds added to every cue's time (positive = later in the video). */
    val cueOffset: Double = 0.0,
    val cueCount: Int = 0,
    val added: Long,
) {
    fun toJson(): JSONObject {
        val o = JSONObject().put("id", id).put("name", name)
        if (videoFile != null) o.put("videoFile", videoFile)
        if (cueFile != null) o.put("cueFile", cueFile)
        return o.put("cueOffset", cueOffset).put("cueCount", cueCount).put("added", Iso.formatUtc(added))
    }

    companion object {
        fun fromJson(o: JSONObject): ShowItem = ShowItem(
            id = (J.string(o, "id") ?: throw J.Bad("id")).uppercase(Locale.US),
            name = J.string(o, "name") ?: throw J.Bad("name"),
            videoFile = J.string(o, "videoFile"),
            cueFile = J.string(o, "cueFile"),
            cueOffset = J.number(o, "cueOffset") ?: 0.0,
            cueCount = (J.number(o, "cueCount") ?: 0.0).toInt(),
            added = readDate(o, "added") ?: 0L,
        )

        fun listToJson(list: List<ShowItem>): JSONArray = JSONArray().also { a -> list.forEach { a.put(it.toJson()) } }

        fun listFromJson(text: String): List<ShowItem> {
            val a = JSONArray(text)
            return (0 until a.length()).map { fromJson(a.getJSONObject(it)) }
        }
    }
}

/** A date written as ISO 8601 text, or as seconds or milliseconds since 1970. */
internal fun readDate(o: JSONObject, key: String): Long? {
    if (!o.has(key) || o.isNull(key)) return null
    return when (val v = o.get(key)) {
        is String -> Iso.parse(v) ?: throw J.Bad(key)
        is Number -> {
            val n = v.toDouble()
            if (n > 1e11) n.toLong() else (n * 1000).toLong()
        }
        else -> throw J.Bad(key)
    }
}

/** Everything the sign can be told to do. The phone page reads and writes this as JSON. */
data class AppSettings(
    val guestName: String = "",
    /** Park ids to show; empty means the default destination's parks. */
    val parkIds: List<String> = emptyList(),
    val countdownTitle: String = "",
    val countdownDate: Long? = null,
    val screens: List<SignScreen> = SignScreen.values().toList(),
    val secondsPerScreen: Double = 15.0,
    val sortByWait: Boolean = true,
    val hideClosed: Boolean = false,
    val use24Hour: Boolean = false,
    val streams: List<StreamLink> = emptyList(),
    /** Up to four stream or show ids. */
    val multiview: List<String> = emptyList(),
    val autoConnectTransmitter: Boolean = true,
    val streamers: Boolean = true,
    val ticker: Boolean = true,
    /** Four digits the phone page asks for. */
    val pin: String = newPin(),
) {
    fun toJson(includePin: Boolean): JSONObject {
        val o = JSONObject()
        o.put("guestName", guestName)
        o.put("parkIds", JSONArray(parkIds))
        o.put("countdownTitle", countdownTitle)
        if (countdownDate != null) o.put("countdownDate", Iso.formatUtc(countdownDate))
        o.put("screens", JSONArray(screens.map { it.raw }))
        o.put("secondsPerScreen", secondsPerScreen)
        o.put("sortByWait", sortByWait)
        o.put("hideClosed", hideClosed)
        o.put("use24Hour", use24Hour)
        o.put("streams", JSONArray().also { a -> streams.forEach { a.put(it.toJson()) } })
        o.put("multiview", JSONArray(multiview))
        o.put("autoConnectTransmitter", autoConnectTransmitter)
        if (includePin) o.put("pin", pin)
        o.put("streamers", streamers)
        o.put("ticker", ticker)
        o.put("seenScreens", JSONArray(SignScreen.values().map { it.raw }))
        return o
    }

    companion object {
        fun newPin(): String = String.format(Locale.US, "%04d", (0..9999).random())

        /** Reads settings; throws when the JSON is not an object or a value has the wrong type. */
        fun fromJson(text: String): AppSettings {
            val o = JSONObject(text)
            val d = AppSettings(pin = "")
            var screens = J.strings(o, "screens")?.mapNotNull { SignScreen.from(it) } ?: d.screens
            // Settings saved before a screen kind existed: switch the new kind on once, in its place.
            val seen = J.strings(o, "seenScreens")
                ?: listOf("welcome", "waits", "greetings", "hours", "countdown", "photos")
            val added = SignScreen.values().filter { it.raw !in seen && it !in screens }
            if (added.isNotEmpty()) {
                val keep = (screens + added).toSet()
                screens = SignScreen.values().filter { it in keep }
            }
            val streamsJson = J.array(o, "streams")
            val p = J.string(o, "pin") ?: ""
            return AppSettings(
                guestName = J.string(o, "guestName") ?: d.guestName,
                parkIds = J.strings(o, "parkIds") ?: d.parkIds,
                countdownTitle = J.string(o, "countdownTitle") ?: d.countdownTitle,
                countdownDate = readDate(o, "countdownDate"),
                screens = screens,
                secondsPerScreen = (J.number(o, "secondsPerScreen") ?: d.secondsPerScreen).coerceIn(5.0, 300.0),
                sortByWait = J.bool(o, "sortByWait") ?: d.sortByWait,
                hideClosed = J.bool(o, "hideClosed") ?: d.hideClosed,
                use24Hour = J.bool(o, "use24Hour") ?: d.use24Hour,
                streams = streamsJson?.let { a ->
                    (0 until a.length()).map { StreamLink.fromJson(a.get(it) as? JSONObject ?: throw J.Bad("streams")) }
                } ?: d.streams,
                multiview = (J.strings(o, "multiview") ?: d.multiview).map { it.uppercase(Locale.US) }.take(4),
                autoConnectTransmitter = J.bool(o, "autoConnectTransmitter") ?: d.autoConnectTransmitter,
                streamers = J.bool(o, "streamers") ?: d.streamers,
                ticker = J.bool(o, "ticker") ?: d.ticker,
                pin = if (p.length == 4 && p.all { it in '0'..'9' }) p else newPin(),
            )
        }
    }
}
