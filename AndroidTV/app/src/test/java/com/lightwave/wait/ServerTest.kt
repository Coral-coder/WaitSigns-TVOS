package com.lightwave.wait

import com.lightwave.wait.core.AppModel
import com.lightwave.wait.core.MemoryKeyValue
import com.lightwave.wait.core.ParksService
import com.lightwave.wait.core.Route
import com.lightwave.wait.core.SignScreen
import com.lightwave.wait.core.Transmitter
import com.lightwave.wait.net.ControlServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.Socket

/** The phone page and the iPhone app talking to the TV over real sockets. */
class ServerTest {
    private class FakeTransmitter : Transmitter {
        var ready = false
        val sent = ArrayList<String>()
        var connects = 0
        var forgets = 0
        override val stateLabel get() = if (ready) "Linked to Test" else "Not linked"
        override val isReady get() = ready
        override val lastSent: String? get() = sent.lastOrNull()
        override fun connect() { connects++ }
        override fun disconnect(forget: Boolean) { if (forget) forgets++ }
        override fun send(hex: String, durationMs: Int): Boolean {
            if (!ready) return false
            sent.add("$hex|$durationMs")
            return true
        }
    }

    private class Reply(val status: Int, val head: String, val body: ByteArray) {
        val text get() = String(body, Charsets.UTF_8)
        val json get() = JSONObject(text)
    }

    private lateinit var root: File
    private lateinit var model: AppModel
    private lateinit var server: ControlServer
    private val tx = FakeTransmitter()
    private var port = 0
    private var pin = ""

    private val destinations = """{"destinations":[{"id":"d","name":"Walt Disney World Resort","slug":"waltdisneyworldresort","parks":[{"id":"p1","name":"Magic Kingdom Park"}]}]}"""
    private val live = """{"id":"p1","name":"Magic Kingdom Park","timezone":"America/New_York","liveData":[
        {"id":"r1","name":"Space Mountain","entityType":"ATTRACTION","status":"OPERATING","queue":{"STANDBY":{"waitTime":45}}},
        {"id":"r2","name":"Big Thunder","entityType":"ATTRACTION","status":"OPERATING","queue":{"STANDBY":{"waitTime":30}}},
        {"id":"r3","name":"Jungle Cruise","entityType":"ATTRACTION","status":"OPERATING","queue":{"STANDBY":{"waitTime":15}}}]}"""

    @Before fun setUp() {
        root = File.createTempFile("ppsrv", "").also { it.delete(); it.mkdirs() }
        val parks = ParksService(fetch = { path ->
            when (path) {
                "destinations" -> destinations
                "entity/p1/live" -> live
                else -> throw java.io.IOException("the service answered 404")
            }
        })
        model = AppModel(root, MemoryKeyValue(), tx, { "<html>page</html>" }, { it.length() > 3 }, parks)
        parks.onRefreshed = { boards -> model.history.record(boards, System.currentTimeMillis()) }
        parks.cycle(emptyList())
        pin = model.settings.pin
        server = ControlServer(model.media.incomingDir, { model.media.freeSpace() }, { synchronized(model) { model.handle(it) } })
        server.start()
        server.start() // a second call must not start a second listener
        val until = System.currentTimeMillis() + 5000
        while (server.port == null && System.currentTimeMillis() < until) Thread.sleep(20)
        port = server.port ?: error("server did not start: ${server.problem}")
    }

    @After fun tearDown() {
        server.stop()
        model.parks.close()
        root.deleteRecursively()
    }

    private fun raw(request: ByteArray): Reply {
        Socket("127.0.0.1", port).use { s ->
            s.soTimeout = 10_000
            s.getOutputStream().write(request)
            s.getOutputStream().flush()
            val all = ByteArrayOutputStream()
            val buf = ByteArray(8192)
            while (true) {
                val n = try { s.getInputStream().read(buf) } catch (e: java.net.SocketException) { -1 }
                if (n < 0) break
                all.write(buf, 0, n)
            }
            val bytes = all.toByteArray()
            val text = String(bytes, Charsets.ISO_8859_1)
            val split = text.indexOf("\r\n\r\n")
            assertTrue("no header end in: $text", split > 0)
            val head = text.substring(0, split)
            val status = head.split(" ")[1].toInt()
            return Reply(status, head, bytes.copyOfRange(split + 4, bytes.size))
        }
    }

    private fun call(method: String, path: String, body: ByteArray? = null, withPin: Boolean = true, type: String? = null): Reply {
        val head = StringBuilder("$method $path HTTP/1.1\r\nHost: tv\r\n")
        if (withPin) head.append("X-Pin: $pin\r\n")
        if (type != null) head.append("Content-Type: $type\r\n")
        if (body != null) head.append("Content-Length: ${body.size}\r\n")
        head.append("\r\n")
        return raw(head.toString().toByteArray() + (body ?: ByteArray(0)))
    }

    private fun postJson(path: String, json: String) = call("POST", path, json.toByteArray(), type = "application/json")

    @Test fun iPhoneAppReadsHistoryWithNoCode() {
        // Exactly what Park Pulse on iPhone sends.
        val reply = raw("GET /api/history?since=2020-01-01 HTTP/1.1\r\nHost: parkwait.local\r\nConnection: close\r\n\r\n".toByteArray())
        assertEquals(200, reply.status)
        assertTrue(reply.head.startsWith("HTTP/1.1 200 "))
        val days = JSONArray(reply.text)
        assertEquals(1, days.length())
        val day = days.getJSONObject(0)
        for (key in listOf("date", "weekday", "series", "names", "parkOf")) assertTrue(key, day.has(key))
        assertTrue(day.getJSONObject("series").has("r1"))
        assertTrue(day.getJSONObject("series").has("park:p1"))
        assertEquals("[]", raw("GET /api/history?since=9999-01-01 HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray()).text)
    }

    @Test fun pageIsServedAndTheRestNeedsTheCode() {
        val page = call("GET", "/?pin=$pin", withPin = false)
        assertEquals(200, page.status)
        assertTrue(page.head.lowercase().contains("content-type: text/html"))
        assertEquals("<html>page</html>", page.text)
        assertEquals(404, call("GET", "/favicon.ico", withPin = false).status)
        val denied = call("GET", "/api/state", withPin = false)
        assertEquals(401, denied.status)
        assertEquals("Wrong code", denied.json.getString("error"))
        assertEquals(200, call("GET", "/api/state?pin=$pin", withPin = false).status)
        assertEquals(404, call("GET", "/api/nope").status)
    }

    @Test fun stateHasWhatThePageReads() {
        val s = call("GET", "/api/state").json
        for (key in listOf("settings", "shows", "videoReady", "photos", "parks", "defaultParks", "transmitter", "route")) {
            assertTrue(key, s.has(key))
        }
        assertFalse(s.getJSONObject("settings").has("pin"))
        assertEquals("sign", s.getString("route"))
        val park = s.getJSONArray("parks").getJSONObject(0)
        assertEquals("p1", park.getString("id"))
        assertEquals("Magic Kingdom Park", park.getString("name"))
        assertEquals("Walt Disney World Resort", park.getString("destination"))
        assertEquals("p1", s.getJSONArray("defaultParks").getString(0))
        assertEquals("Not linked", s.getJSONObject("transmitter").getString("state"))
        assertFalse(s.getJSONObject("transmitter").getBoolean("ready"))
    }

    @Test fun settingsFromThePageAreKeptAndTheCodeStays() {
        val s = call("GET", "/api/state").json.getJSONObject("settings")
        s.put("guestName", "Sam")
        s.put("secondsPerScreen", 20)
        s.put("use24Hour", true)
        s.put("autoConnectTransmitter", false)
        s.put("streams", JSONArray().put(JSONObject().put("id", "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE").put("name", "Cam").put("url", "https://example.com/a.m3u8")))
        val back = postJson("/api/settings", s.toString())
        assertEquals(200, back.status)
        assertEquals("Sam", model.settings.guestName)
        assertEquals(20.0, model.settings.secondsPerScreen, 0.0)
        assertTrue(model.settings.use24Hour)
        assertEquals(pin, model.settings.pin)
        assertEquals(400, postJson("/api/settings", "not json").status)
        assertEquals("Couldn't read the settings", postJson("/api/settings", """{"ticker":7}""").json.getString("error"))
        // Turning auto-link on asks the transmitter to link.
        s.put("autoConnectTransmitter", true)
        postJson("/api/settings", s.toString())
        assertEquals(1, tx.connects)
        // Play the stream, then leave.
        assertEquals("stream", call("POST", "/api/stream/play?id=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee").json.getString("route"))
        assertEquals(Route.Stream("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"), model.route)
        assertEquals(404, call("POST", "/api/stream/play?id=11111111-2222-3333-4444-555555555555").status)
        assertEquals("menu", call("POST", "/api/screen?name=menu").json.getString("route"))
        assertEquals("sign", call("POST", "/api/screen?name=hours").json.getString("route"))
        assertEquals(SignScreen.HOURS, model.jumpRequest?.first)
        assertEquals(400, call("POST", "/api/screen?name=bogus").status)
    }

    @Test fun photosArriveAndWrongOnesAreTurnedAway() {
        val jpg = ByteArray(5000) { (it % 251).toByte() }
        val ok = call("POST", "/api/upload/photo?name=Beach%20day.JPG", jpg, type = "application/octet-stream")
        assertEquals(200, ok.status)
        assertEquals("Beach day.jpg", ok.json.getJSONArray("photos").getString(0))
        assertTrue(model.media.photoFile("Beach day.jpg").readBytes().contentEquals(jpg))
        // Same name again gets a number.
        call("POST", "/api/upload/photo?name=Beach%20day.JPG", jpg)
        assertEquals(setOf("Beach day.jpg", "Beach day-2.jpg"), model.media.photos.toSet())
        assertEquals("Photos must be JPEG, PNG or HEIC", call("POST", "/api/upload/photo?name=notes.txt", jpg).json.getString("error"))
        // Three bytes: the stand-in for a picture the TV can't open.
        assertEquals(400, call("POST", "/api/upload/photo?name=tiny.heic", byteArrayOf(1, 2, 3)).status)
        // No code: turned away, and nothing is left behind.
        assertEquals(401, call("POST", "/api/upload/photo?name=x.jpg", jpg, withPin = false).status)
        assertEquals(0, model.media.incomingDir.list()!!.size)
        assertEquals(1, call("POST", "/api/photo/delete?name=Beach%20day.jpg").json.getJSONArray("photos").length())
        assertFalse(model.media.photoFile("Beach day.jpg").exists())
        // A name that points outside the folder deletes nothing.
        call("POST", "/api/photo/delete?name=..%2F..%2Fsettings")
        assertEquals(1, model.media.photos.size)
    }

    @Test fun showsWithVideoAndBandCues() {
        val made = postJson("/api/show/new", """{"name":"  Fireworks  "}""").json
        val id = made.getString("id")
        assertEquals("Fireworks", model.store.show(id)?.name)
        assertEquals(404, call("POST", "/api/show/play?id=$id").status)
        val video = ByteArray(3 * 1024 * 1024) { (it % 253).toByte() } // big enough to stream to disk
        val up = call("POST", "/api/upload/video?show=$id&ext=MP4", video)
        assertEquals(200, up.status)
        assertEquals(id, up.json.getJSONArray("videoReady").getString(0))
        val file = model.media.showFile(model.store.show(id)!!.videoFile!!)
        assertEquals(video.size.toLong(), file.length())
        assertTrue(file.readBytes().contentEquals(video))
        assertEquals("Videos must be MP4, MOV or M4V", call("POST", "/api/upload/video?show=$id&ext=avi", video.copyOf(10)).json.getString("error"))
        assertEquals(404, call("POST", "/api/upload/video?show=11111111-2222-3333-4444-555555555555&ext=mp4", video.copyOf(10)).status)
        val csv = "0,E90501\n500,E90501\n9000,AA55\n".toByteArray()
        assertEquals(200, call("POST", "/api/upload/cues?show=$id", csv).status)
        assertEquals(2, model.store.show(id)!!.cueCount)
        assertEquals("No packets found in that capture log", call("POST", "/api/upload/cues?show=$id", "hello\n".toByteArray()).json.getString("error"))
        assertEquals(2, model.store.show(id)!!.cueCount)
        assertEquals(0, model.media.incomingDir.list()!!.size)
        postJson("/api/show/update", """{"id":"$id","cueOffset":2.5,"name":"Night show"}""")
        assertEquals(2.5, model.store.show(id)!!.cueOffset, 0.0)
        assertEquals("Night show", model.store.show(id)!!.name)
        postJson("/api/show/update", """{"id":"$id","cueOffset":99999}""")
        assertEquals(600.0, model.store.show(id)!!.cueOffset, 0.0)
        val playing = call("POST", "/api/show/play?id=$id").json
        assertEquals("show", playing.getString("route"))
        assertEquals(id, playing.getString("playing"))
        // Removing the show that is playing goes back to the menu and clears its files.
        assertEquals("menu", call("POST", "/api/show/delete?id=$id").json.getString("route"))
        assertFalse(file.exists())
        assertEquals(0, model.media.showsDir.list()!!.size)
    }

    @Test fun transmitterButtons() {
        assertEquals("Enter a packet in hex", postJson("/api/transmitter/test", """{"hex":"zz","ms":3000}""").json.getString("error"))
        val off = postJson("/api/transmitter/test", """{"hex":"E9 05 01","ms":3000}""")
        assertEquals(409, off.status)
        assertEquals("Transmitter isn't linked", off.json.getString("error"))
        tx.ready = true
        assertEquals(200, postJson("/api/transmitter/test", """{"hex":"E9 05 01","ms":3000}""").status)
        assertEquals(1, tx.sent.size)
        assertTrue(tx.sent[0].endsWith("|3000"))
        call("POST", "/api/transmitter/connect")
        call("POST", "/api/transmitter/forget")
        assertEquals(1, tx.connects)
        assertEquals(1, tx.forgets)
    }

    @Test fun brokenRequestsGetAnAnswerAndTheServerLives() {
        assertEquals(400, raw("NONSENSE\r\n\r\n".toByteArray()).status)
        assertNotNull(call("GET", "/api/state").json)
        // A new code locks the old one out.
        val old = pin
        model.newPin()
        assertEquals(401, call("GET", "/api/state").status)
        pin = model.settings.pin
        assertTrue(pin != old || call("GET", "/api/state").status == 200)
    }
}
