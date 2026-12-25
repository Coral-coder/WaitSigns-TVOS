package com.lightwave.wait.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale

/** What fills the screen. */
sealed class Route {
    object Sign : Route()
    object Menu : Route()
    object Multiview : Route()
    /** The yule log, opened from the menu. */
    object YuleLog : Route()
    data class Show(val id: String) : Route()
    data class Stream(val id: String) : Route()

    val isVideo: Boolean get() = this is Show || this is Stream || this is Multiview || this is YuleLog
}

/** The Bluetooth link to the ESP32 transmitter, as the rest of the app sees it. */
interface Transmitter {
    val stateLabel: String
    val isReady: Boolean
    val lastSent: String?
    fun connect()
    fun disconnect(forget: Boolean)
    /** Puts one packet on air. False when the link isn't ready. */
    fun send(hex: String, durationMs: Int): Boolean
}

/**
 * Holds every service and answers the phone page's requests. Everything here runs on one thread
 * (the screen's); the phone server hands its requests over to that thread.
 */
class AppModel(
    root: File,
    kv: KeyValue,
    val transmitter: Transmitter,
    private val pageHtml: () -> String,
    private val canShowPhoto: (File) -> Boolean = { true },
    val parks: ParksService = ParksService(),
) {
    val store = SettingsStore(kv)
    val yule = YuleChoices(kv)
    val media = MediaStore(File(root, "Media"))
    /** Waits recorded all day; iPhone, iPad and Mac copy them to learn from. */
    val history = HistoryStore(File(root, "History"))

    /** Called after anything the screen shows has changed. */
    var onChange: (() -> Unit)? = null

    var route: Route = Route.Sign
        set(value) {
            if (value != field) {
                field = value
                onChange?.invoke()
            }
        }

    /** A one-line message shown on the menu (cleared after a while). */
    var notice: String? = null
        set(value) {
            field = value
            onChange?.invoke()
        }

    /** Bumped when the phone asks the sign to jump to a screen. */
    var jumpRequest: Pair<SignScreen, Int>? = null
        private set
    private var jumpCounter = 0
    private var started = false

    var settings: AppSettings
        get() = store.settings
        set(value) {
            val parksChanged = value.parkIds != store.settings.parkIds
            val changed = value != store.settings
            store.settings = value
            if (parksChanged) parks.start(value.parkIds)
            if (changed) onChange?.invoke()
        }

    fun start() {
        if (started) return
        started = true
        parks.onRefreshed = { boards -> history.record(boards, System.currentTimeMillis()) }
        parks.start(settings.parkIds)
        media.cleanIncoming()
    }

    fun jump(screen: SignScreen) {
        jumpCounter += 1
        jumpRequest = Pair(screen, jumpCounter)
        if (route == Route.Sign) onChange?.invoke() else route = Route.Sign
    }

    /** The screen the phone asked the sign to jump to, handed out once. */
    fun takeJump(): SignScreen? {
        val asked = jumpRequest ?: return null
        jumpRequest = null
        return asked.first
    }

    fun newPin() {
        settings = settings.copy(pin = AppSettings.newPin())
    }

    // Phone requests

    fun handle(req: HttpRequest): HttpResponse {
        if (req.method == "GET" && (req.path == "/" || req.path == "/index.html")) {
            return HttpResponse.html(pageHtml())
        }
        if (!req.path.startsWith("/api/")) return drop(req, 404, "Not found")
        // Recorded wait times are public park data; Park Pulse on iPhone, iPad and Mac reads them
        // with no code so it can learn while the TV records.
        if (req.method == "GET" && req.path == "/api/history") {
            return HttpResponse.json(history.export(req.query["since"] ?: "0000-00-00"))
        }
        val pin = req.headers["x-pin"] ?: req.query["pin"] ?: ""
        if (pin != settings.pin) return drop(req, 401, "Wrong code")

        when (req.method + " " + req.path) {
            "GET /api/state" -> return state()

            "POST /api/settings" -> {
                val s = try {
                    AppSettings.fromJson(String(req.body, Charsets.UTF_8))
                } catch (e: Exception) {
                    return HttpResponse.error(400, "Couldn't read the settings")
                }
                val wasAuto = settings.autoConnectTransmitter
                settings = s.copy(pin = settings.pin)
                if (s.autoConnectTransmitter && !wasAuto) transmitter.connect()
                return state()
            }

            "POST /api/upload/photo" -> {
                val file = req.bodyFile ?: return HttpResponse.error(400, "No file")
                val name = req.query["name"] ?: "photo.jpg"
                if (MediaStore.extension(name) !in MediaStore.PHOTO_EXTENSIONS) {
                    return drop(req, 400, "Photos must be JPEG, PNG or HEIC")
                }
                // Not every TV can open every picture type (HEIC from an iPhone, mostly).
                if (!canShowPhoto(file)) return drop(req, 400, "This TV can't show that photo. Send it as JPEG or PNG")
                media.addPhoto(file, name) ?: return HttpResponse.error(500, "Couldn't save the photo")
                onChange?.invoke()
                return state()
            }

            "POST /api/photo/delete" -> {
                media.deletePhoto(req.query["name"] ?: "")
                onChange?.invoke()
                return state()
            }

            "POST /api/show/new" -> {
                val body = jsonBody(req)
                val name = ((body?.opt("name") as? String) ?: "").trim()
                val show = ShowItem(
                    id = newId(),
                    name = if (name.isEmpty()) "Show ${store.shows.size + 1}" else name.take(80),
                    added = System.currentTimeMillis(),
                )
                store.shows = store.shows + show
                onChange?.invoke()
                return HttpResponse.json(JSONObject().put("id", show.id))
            }

            "POST /api/upload/video" -> {
                val file = req.bodyFile ?: return HttpResponse.error(400, "No file")
                val id = uuid(req.query["show"])
                val show = id?.let { store.show(it) } ?: return drop(req, 404, "No such show")
                val ext = (req.query["ext"] ?: "mp4").lowercase(Locale.US)
                if (ext !in MediaStore.VIDEO_EXTENSIONS) return drop(req, 400, "Videos must be MP4, MOV or M4V")
                val placed = media.placeShowFile(file, show.id, ext, show.videoFile)
                    ?: return HttpResponse.error(500, "Couldn't save the video")
                store.updateShow(show.id) { it.copy(videoFile = placed) }
                onChange?.invoke()
                return state()
            }

            "POST /api/upload/cues" -> {
                val file = req.bodyFile ?: return HttpResponse.error(400, "No file")
                val id = uuid(req.query["show"])
                val show = id?.let { store.show(it) } ?: return drop(req, 404, "No such show")
                val text = try { file.readText(Charsets.UTF_8) } catch (e: Exception) { "" }
                val built = CueBuilder.build(text)
                if (built.cues.isEmpty()) return drop(req, 400, "No packets found in that capture log")
                val placed = media.placeShowFile(file, show.id, "csv", show.cueFile)
                    ?: return HttpResponse.error(500, "Couldn't save the capture log")
                store.updateShow(show.id) { it.copy(cueFile = placed, cueCount = built.cues.size) }
                onChange?.invoke()
                return state()
            }

            "POST /api/show/update" -> {
                val body = jsonBody(req)
                val id = uuid(body?.opt("id") as? String)
                if (body == null || id == null || store.show(id) == null) return HttpResponse.error(404, "No such show")
                store.updateShow(id) { old ->
                    var show = old
                    val n = body.opt("name") as? String
                    if (n != null && n.trim().isNotEmpty()) show = show.copy(name = n.take(80))
                    val o = (body.opt("cueOffset") as? Number)?.toDouble()
                    if (o != null) show = show.copy(cueOffset = o.coerceIn(-600.0, 600.0))
                    val cues = show.cueFile
                    if (body.opt("removeCues") == true && cues != null) {
                        if (MediaStore.isPlainName(cues)) media.showFile(cues).delete()
                        show = show.copy(cueFile = null, cueCount = 0)
                    }
                    show
                }
                onChange?.invoke()
                return state()
            }

            "POST /api/show/delete" -> {
                val id = uuid(req.query["id"])
                val show = id?.let { store.show(it) } ?: return HttpResponse.error(404, "No such show")
                if (route == Route.Show(show.id)) route = Route.Menu
                media.deleteShowFiles(show)
                store.shows = store.shows.filter { it.id != show.id }
                settings = settings.copy(multiview = settings.multiview.filter { it != show.id })
                onChange?.invoke()
                return state()
            }

            "POST /api/show/play" -> {
                val id = uuid(req.query["id"])
                val show = id?.let { store.show(it) }
                if (show == null || !media.fileExists(show.videoFile)) {
                    return HttpResponse.error(404, "That show has no video on this TV")
                }
                route = Route.Show(show.id)
                return state()
            }

            "POST /api/stream/play" -> {
                val id = uuid(req.query["id"])
                if (id == null || settings.streams.none { it.id == id }) return HttpResponse.error(404, "No such stream")
                route = Route.Stream(id)
                return state()
            }

            "POST /api/screen" -> {
                when (val name = req.query["name"] ?: "") {
                    "sign" -> route = Route.Sign
                    "menu" -> route = Route.Menu
                    "multiview" -> route = Route.Multiview
                    "yulelog" -> route = Route.YuleLog
                    else -> jump(SignScreen.from(name) ?: return HttpResponse.error(400, "Unknown screen"))
                }
                return state()
            }

            "POST /api/transmitter/connect" -> {
                transmitter.connect()
                return state()
            }

            "POST /api/transmitter/forget" -> {
                transmitter.disconnect(forget = true)
                return state()
            }

            "POST /api/transmitter/test" -> {
                val body = jsonBody(req)
                val hex = (body?.opt("hex") as? String) ?: ""
                val ms = (body?.opt("ms") as? Number)?.toInt() ?: 3000
                if (CueBuilder.canonicalHex(hex).length < 6) return HttpResponse.error(400, "Enter a packet in hex")
                if (!transmitter.send(hex, ms)) return HttpResponse.error(409, "Transmitter isn't linked")
                return state()
            }

            else -> return drop(req, 404, "Not found")
        }
    }

    /** Answers with an error and throws away any file the request brought. */
    private fun drop(req: HttpRequest, status: Int, message: String): HttpResponse {
        req.bodyFile?.delete()
        return HttpResponse.error(status, message)
    }

    private fun jsonBody(req: HttpRequest): JSONObject? =
        try { JSONObject(String(req.body, Charsets.UTF_8)) } catch (e: Exception) { null }

    private fun state(): HttpResponse {
        val out = JSONObject()
        out.put("settings", settings.toJson(includePin = false))
        out.put("shows", ShowItem.listToJson(store.shows))
        out.put("videoReady", JSONArray(store.shows.filter { media.fileExists(it.videoFile) }.map { it.id }))
        out.put("photos", JSONArray(media.photos))
        out.put("parks", JSONArray().also { a ->
            for ((park, destination) in parks.allParks) {
                a.put(JSONObject().put("id", park.id).put("name", park.name).put("destination", destination))
            }
        })
        out.put("defaultParks", JSONArray(parks.resolvedParkIds(emptyList())))
        out.put("transmitter", JSONObject().put("state", transmitter.stateLabel).put("ready", transmitter.isReady))
        media.freeSpace()?.let { out.put("freeBytes", it) }
        when (val r = route) {
            Route.Sign -> out.put("route", "sign")
            Route.Menu -> out.put("route", "menu")
            Route.Multiview -> out.put("route", "multiview")
            Route.YuleLog -> out.put("route", "yulelog")
            is Route.Show -> out.put("route", "show").put("playing", r.id)
            is Route.Stream -> out.put("route", "stream").put("playing", r.id)
        }
        return HttpResponse.json(out)
    }

    companion object {
        private val uuidShape = Regex("[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

        /** A show or stream id as the app keeps it (upper case), or null when it isn't one. */
        fun uuid(text: String?): String? =
            if (text != null && uuidShape.matches(text)) text.uppercase(Locale.US) else null
    }
}
