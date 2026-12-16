package com.lightwave.wait

import com.lightwave.wait.core.AppSettings
import com.lightwave.wait.core.ClockText
import com.lightwave.wait.core.CueBuilder
import com.lightwave.wait.core.CueCursor
import com.lightwave.wait.core.DayRecord
import com.lightwave.wait.core.GeoPoint
import com.lightwave.wait.core.History
import com.lightwave.wait.core.HttpParse
import com.lightwave.wait.core.Iso
import com.lightwave.wait.core.MapMath
import com.lightwave.wait.core.MediaStore
import com.lightwave.wait.core.ParkBoard
import com.lightwave.wait.core.ParkData
import com.lightwave.wait.core.ParksService
import com.lightwave.wait.core.RideStatus
import com.lightwave.wait.core.RideWait
import com.lightwave.wait.core.SeededRandom
import com.lightwave.wait.core.ShowItem
import com.lightwave.wait.core.SignLogic
import com.lightwave.wait.core.SignScreen
import com.lightwave.wait.core.SignSlide
import com.lightwave.wait.core.StreamLink
import com.lightwave.wait.core.UpdateInfo
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.TimeZone

class CoreTest {
    private val ny = TimeZone.getTimeZone("America/New_York")
    private val utc = TimeZone.getTimeZone("UTC")

    // 2026-12-16T15:00:00Z
    private val noon = 1_797_433_200_000L

    @Test fun isoReadsZonesAndFractions() {
        assertEquals(noon, Iso.parse("2026-12-16T15:00:00Z"))
        assertEquals(noon, Iso.parse("2026-12-16T10:00:00-05:00"))
        assertEquals(noon, Iso.parse("2026-12-16T10:00:00-0500"))
        assertEquals(noon + 250, Iso.parse("2026-12-16T15:00:00.25Z"))
        assertEquals(noon, Iso.parse("2026-12-16T15:00Z"))
        assertEquals(noon, Iso.parse("2026-12-16T10:00:00", ny))
        assertNull(Iso.parse("next tuesday"))
        assertEquals("2026-12-16T15:00:00Z", Iso.formatUtc(noon))
        assertEquals(noon, Iso.parse(Iso.formatUtc(noon)))
        assertNull(Iso.zone("Not/AZone"))
        assertEquals("America/New_York", Iso.zone("America/New_York")?.id)
    }

    @Test fun settingsRoundTripKeepsEverything() {
        val s = AppSettings(
            guestName = "Sam", parkIds = listOf("a", "b"), countdownTitle = "Trip", countdownDate = noon,
            screens = listOf(SignScreen.WAITS, SignScreen.MAP), secondsPerScreen = 20.0, sortByWait = false,
            hideClosed = true, use24Hour = true,
            streams = listOf(StreamLink("11111111-2222-3333-4444-555555555555", "Cam", "https://example.com/a.m3u8")),
            multiview = listOf("11111111-2222-3333-4444-555555555555"), autoConnectTransmitter = false,
            streamers = false, ticker = false, pin = "0420",
        )
        val back = AppSettings.fromJson(s.toJson(includePin = true).toString())
        assertEquals(s, back)
        val shared = s.toJson(includePin = false)
        assertFalse(shared.has("pin"))
        // What the phone page posts back has no code in it: the TV keeps its own.
        assertEquals(4, AppSettings.fromJson(shared.toString()).pin.length)
    }

    @Test fun settingsFromOlderVersionsGainNewScreensOnce() {
        val old = """{"screens":["welcome","waits","photos"],"pin":"1234"}"""
        assertEquals(
            listOf(SignScreen.WELCOME, SignScreen.WAITS, SignScreen.MAP, SignScreen.PHOTOS),
            AppSettings.fromJson(old).screens,
        )
        val seen = """{"screens":["welcome","waits"],"seenScreens":["welcome","waits","greetings","map","hours","countdown","photos"]}"""
        assertEquals(listOf(SignScreen.WELCOME, SignScreen.WAITS), AppSettings.fromJson(seen).screens)
    }

    @Test fun settingsRejectWrongTypesAndClamp() {
        var threw = false
        try { AppSettings.fromJson("""{"sortByWait":"yes"}""") } catch (e: Exception) { threw = true }
        assertTrue(threw)
        threw = false
        try { AppSettings.fromJson("[]") } catch (e: Exception) { threw = true }
        assertTrue(threw)
        assertEquals(300.0, AppSettings.fromJson("""{"secondsPerScreen":900}""").secondsPerScreen, 0.0)
        assertEquals(5.0, AppSettings.fromJson("""{"secondsPerScreen":1}""").secondsPerScreen, 0.0)
        assertEquals(noon, AppSettings.fromJson("""{"countdownDate":"2026-12-16T15:00:00Z"}""").countdownDate)
        assertNull(AppSettings.fromJson("{}").countdownDate)
    }

    @Test fun youTubeLinksAreRecognised() {
        fun yt(u: String) = StreamLink("x", "n", u).youTubeWatchUrl
        assertEquals("https://www.youtube.com/watch?v=abc123", yt("https://youtu.be/abc123"))
        assertEquals("https://www.youtube.com/watch?v=abc123", yt("https://www.youtube.com/watch?v=abc123&t=4"))
        assertEquals("https://www.youtube.com/live/xyz", yt("https://m.youtube.com/live/xyz?si=1"))
        assertNull(yt("https://example.com/stream.m3u8"))
        assertNull(yt("https://notyoutube.com/watch?v=1"))
    }

    @Test fun showsRoundTrip() {
        val show = ShowItem("11111111-2222-3333-4444-555555555555", "Fireworks", "v.mp4", "c.csv", 1.5, 12, noon)
        assertEquals(listOf(show), ShowItem.listFromJson(ShowItem.listToJson(listOf(show)).toString()))
    }

    private val liveJson = """
    {"id":"p1","name":"Magic Kingdom Park","entityType":"PARK","timezone":"America/New_York","liveData":[
      {"id":"r1","name":" Space Mountain ","entityType":"ATTRACTION","status":"OPERATING","queue":{"STANDBY":{"waitTime":45.4},"SINGLE_RIDER":{"waitTime":10}}},
      {"id":"r2","name":"Haunted Mansion","entityType":"ATTRACTION","status":"DOWN","queue":{"STANDBY":{"waitTime":null}}},
      {"id":"r3","name":"TRON","entityType":"ATTRACTION","status":"OPERATING","queue":{"BOARDING_GROUP":{"currentGroupStart":10,"currentGroupEnd":25,"allocationStatus":"AVAILABLE"}}},
      {"id":"r4","name":"Guardians","entityType":"ATTRACTION","status":"OPERATING","queue":{"BOARDING_GROUP":{"allocationStatus":"CLOSED"}}},
      {"id":"g1","name":"Meet Mickey at Town Square","entityType":"ATTRACTION","status":"OPERATING","queue":{"STANDBY":{"waitTime":30}}},
      {"id":"s1","name":"Happily Ever After","entityType":"SHOW","showtimes":[{"startTime":"2026-12-16T20:00:00-05:00"},{"startTime":"2026-12-16T08:00:00-05:00"}]},
      {"id":"d1","name":"Cafe","entityType":"RESTAURANT","status":"OPERATING"},
      {"name":"no id","entityType":"ATTRACTION"}
    ]}"""

    @Test fun liveDataBecomesRidesGreetingsAndShows() {
        val board = ParkData.applyLive(ParkBoard("p1", "MK", "America/New_York"), JSONObject(liveJson), noon)
        assertEquals(listOf("r1", "r2", "r3", "r4"), board.rides.map { it.id })
        val space = board.rides[0]
        assertEquals("Space Mountain", space.name)
        assertEquals(45, space.wait)
        assertEquals(10, space.singleRider)
        assertEquals(RideStatus.OPERATING, space.status)
        assertNull(board.rides[1].wait)
        assertEquals(RideStatus.DOWN, board.rides[1].status)
        assertEquals("Groups 10–25", board.rides[2].note)
        assertEquals("Virtual queue: closed", board.rides[3].note)
        assertEquals(listOf("g1"), board.greetings.map { it.id })
        // The 8 AM show ended hours ago; only tonight's is listed.
        assertEquals(1, board.showsToday.size)
        assertEquals(Iso.parse("2026-12-17T01:00:00Z"), board.showsToday[0].start)
        assertEquals(noon, board.liveUpdated)
    }

    @Test fun scheduleKeepsOnlyTodayInTheParksOwnTime() {
        val sched = JSONObject(
            """{"timezone":"America/New_York","schedule":[
            {"date":"2026-12-16","type":"TICKETED_EVENT","description":"","openingTime":"2026-12-16T19:00:00-05:00","closingTime":"2026-12-17T00:00:00-05:00"},
            {"date":"2026-12-16","type":"OPERATING","openingTime":"2026-12-16T09:00:00-05:00","closingTime":"2026-12-16T18:00:00-05:00"},
            {"date":"2026-12-16","type":"EXTRA_HOURS","description":"Early Entry","openingTime":"2026-12-16T08:30:00-05:00","closingTime":"2026-12-16T09:00:00-05:00"},
            {"date":"2026-12-17","type":"OPERATING","openingTime":"2026-12-17T09:00:00-05:00","closingTime":"2026-12-17T22:00:00-05:00"}]}"""
        )
        val board = ParkData.applySchedule(ParkBoard("p1", "MK", "America/New_York"), sched, noon)
        assertEquals(listOf("Early Entry", "Park hours", "Special event"), board.hoursToday.map { it.label })
        assertEquals("OPERATING", board.mainHours?.type)
        assertEquals("9:00 AM – 6:00 PM", ClockText.span(board.mainHours!!, ny, false))
        assertEquals("09:00 – 18:00", ClockText.span(board.mainHours!!, ny, true))
        // 03:00 UTC on the 17th is still the 16th in Florida.
        val late = ParkData.applySchedule(ParkBoard("p1", "MK", "America/New_York"), sched, Iso.parse("2026-12-17T03:00:00Z")!!)
        assertEquals(3, late.hoursToday.size)
    }

    @Test fun destinationsAndDefaultParks() {
        val text = """{"destinations":[
          {"id":"d2","name":"Walt Disney World® Resort","slug":"waltdisneyworldresort","parks":[{"id":"mk","name":"Magic Kingdom Park"},{"id":"ep","name":"EPCOT"}]},
          {"id":"d1","name":"Alton Towers","slug":"altontowers","parks":[{"id":"at","name":"Alton Towers"}]},
          {"id":"d3","slug":"broken"}]}"""
        val list = ParkData.destinations(text)
        assertEquals(listOf("Alton Towers", "Walt Disney World® Resort"), list.map { it.name })
        assertEquals(listOf("mk", "ep"), ParkData.resolvedParkIds(emptyList(), list))
        assertEquals(listOf("at"), ParkData.resolvedParkIds(listOf("at"), list))
        assertEquals(emptyList<String>(), ParkData.resolvedParkIds(emptyList(), emptyList()))
        assertTrue(ParkData.isGreeting("Meet Ariel at Her Grotto"))
        assertFalse(ParkData.isGreeting("Space Mountain"))
    }

    @Test fun placesReadCoordinates() {
        val places = ParkData.places(
            JSONObject("""{"children":[{"id":"r1","entityType":"ATTRACTION","location":{"latitude":28.41,"longitude":-81.57}},{"id":"r2","location":{"latitude":null}},{"id":"r3"}]}""")
        )
        assertEquals(mapOf("r1" to GeoPoint(28.41, -81.57)), places)
    }

    private fun board(id: String, waits: List<Int?>, at: Long = noon) = ParkBoard(
        id, "Park $id", "America/New_York",
        rides = waits.mapIndexed { i, w -> RideWait("$id-r$i", "Ride $i", RideStatus.OPERATING, w, null, null) },
        liveUpdated = at,
    )

    @Test fun historyExportsTheShapeTheIPhoneAppReads() {
        val h = History()
        val dirty = h.record(listOf(board("p", listOf(10, 20, 30, null))), noon)
        assertEquals(setOf("2026-12-16"), dirty)
        // Readings older than ten minutes are not counted again.
        assertTrue(h.record(listOf(board("q", listOf(5, 5, 5), noon - 700_000)), noon).isEmpty())
        val out = JSONArray(h.export("0000-00-00"))
        assertEquals(1, out.length())
        val day = out.getJSONObject(0)
        for (key in listOf("date", "weekday", "series", "names", "parkOf")) assertTrue(key, day.has(key))
        assertEquals("2026-12-16", day.getString("date"))
        assertEquals(4, day.getInt("weekday")) // Wednesday, with Sunday as 1
        val series = day.getJSONObject("series")
        val ride = series.getJSONObject("p-r1")
        assertEquals(96, ride.getJSONArray("w").length())
        assertEquals(96, ride.getJSONArray("n").length())
        val slot = 10 * 4 // 10:00 in Florida
        assertEquals(200, ride.getJSONArray("w").getInt(slot))
        assertEquals(1, ride.getJSONArray("n").getInt(slot))
        assertEquals(-1, ride.getJSONArray("w").getInt(slot + 1))
        assertEquals(200, series.getJSONObject("park:p").getJSONArray("w").getInt(slot))
        assertEquals("Park p", day.getJSONObject("names").getString("park:p"))
        assertEquals("p", day.getJSONObject("parkOf").getString("p-r0"))
        assertEquals("[]", h.export("2026-12-17"))
        // A second reading in the same quarter hour averages in.
        h.record(listOf(board("p", listOf(20, 20, 30, null), noon + 60_000)), noon + 60_000)
        val again = JSONArray(h.export("2026-12-16")).getJSONObject(0).getJSONObject("series").getJSONObject("p-r0")
        assertEquals(150, again.getJSONArray("w").getInt(slot))
        assertEquals(2, again.getJSONArray("n").getInt(slot))
        // What is written to disk reads back the same.
        val rec = DayRecord.fromJson(day.toString())
        assertNotNull(rec)
        assertEquals(day.toString().length, rec!!.toJson().toString().length)
    }

    @Test fun cuesGroupRepeatsAndFollowSeeks() {
        val csv = "time_ms,hex\n1000,E9 05 01\n1500,E9 05 01\n2000,E9 05 01\r\n9000,8301AA\nbad,row\n9100,zz\n"
        val built = CueBuilder.build(csv)
        assertEquals(4, built.rows)
        assertEquals(2, built.cues.size)
        val first = built.cues[0]
        assertEquals(0.0, first.at, 0.0)
        assertEquals("8301E90501", first.hex)
        assertEquals(1400, first.durationMs) // 1000 ms of repeats plus the tail
        assertEquals(8.0, built.cues[1].at, 0.0)
        assertEquals("8301AA", built.cues[1].hex)
        assertEquals(400, built.cues[1].durationMs) // a single sighting: just the tail

        val cursor = CueCursor(built.cues, 0.5)
        assertNull(cursor.advance(0.0))
        assertNull(cursor.advance(0.4))
        assertEquals("8301E90501", cursor.advance(0.55)?.hex)
        assertNull(cursor.advance(0.6))
        assertEquals("8301AA", cursor.advance(8.5)?.hex.let { it ?: cursor.advance(8.55)?.hex })
        // A long hold that is still on air when the viewer skips into it is sent again.
        val longRun = (0..50).joinToString("\n") { "${it * 1000},AB12" }
        val held = CueCursor(CueBuilder.build(longRun).cues, 0.0)
        val resumed = held.advance(5.0)
        assertEquals("8301AB12", resumed?.hex)
        assertTrue(resumed!!.durationMs in 300..12_000)
        assertEquals("", CueBuilder.canonicalHex("xyz"))
    }

    @Test fun httpHeadAndQuery() {
        val req = HttpParse.head("POST /api/upload/photo?name=My%20Pic%2B1.jpg&pin=0042 HTTP/1.1\r\nHost: tv\r\nX-Pin: 0042\r\nContent-Length: 12")!!
        assertEquals("POST", req.method)
        assertEquals("/api/upload/photo", req.path)
        assertEquals("My Pic+1.jpg", req.query["name"])
        assertEquals("0042", req.headers["x-pin"])
        assertEquals("12", req.headers["content-length"])
        assertNull(HttpParse.head("garbage"))
        assertEquals("a b%", HttpParse.percentDecode("a%20b%"))
    }

    @Test fun slidesFollowTheChosenScreens() {
        val many = board("p", (1..20).map { it })
        val few = ParkBoard("q", "Park q", "America/New_York")
        val places = (0..5).associate { "p-r$it" to GeoPoint(28.0 + it * 0.001, -81.0) }
        val settings = AppSettings(countdownDate = noon + 86_400_000L)
        val slides = SignLogic.buildSlides(settings, listOf(many, few), places, listOf("a.jpg", "b.jpg"), 3, noon)
        assertEquals(
            listOf("welcome", "waits-p-0", "waits-p-1", "waits-p-2", "waits-q-0", "map-p", "hours", "countdown", "photo-b.jpg"),
            slides.map { it.id },
        )
        assertTrue(slides[1] is SignSlide.Waits)
        // Longest waits first, nine to a page.
        assertEquals((20 downTo 12).toList(), SignLogic.pageOf(SignLogic.rides(many, settings), 0).map { it.wait })
        assertEquals(listOf(2, 1), SignLogic.pageOf(SignLogic.rides(many, settings), 2).map { it.wait })
        // A countdown more than a day past is dropped; no boards means no hours slide.
        val past = SignLogic.buildSlides(settings.copy(countdownDate = noon - 2 * 86_400_000L), emptyList(), emptyMap(), emptyList(), 0, noon)
        assertEquals(listOf("welcome"), past.map { it.id })
        assertTrue(SignLogic.buildSlides(settings.copy(screens = emptyList()), listOf(many), places, emptyList(), 0, noon).isEmpty())
    }

    @Test fun rideOrderAndTicker() {
        val b = ParkBoard(
            "p", "Magic Kingdom", "America/New_York",
            rides = listOf(
                RideWait("a", "Alpha", RideStatus.OPERATING, 30, null, null),
                RideWait("b", "Beta", RideStatus.CLOSED, null, null, null),
                RideWait("c", "Gamma", RideStatus.OPERATING, null, null, null),
                RideWait("d", "Delta", RideStatus.OPERATING, 5, null, null),
                RideWait("e", "Echo", RideStatus.OPERATING, 60, null, null),
                RideWait("f", "Fox", RideStatus.OPERATING, 10, null, null),
            ),
            showsToday = listOf(com.lightwave.wait.core.ShowTimeEntry("Parade", noon + 3_600_000L)),
        )
        val s = AppSettings()
        assertEquals(listOf("Echo", "Alpha", "Fox", "Delta", "Gamma", "Beta"), SignLogic.rides(b, s).map { it.name })
        assertEquals(listOf("Alpha", "Delta", "Echo", "Fox", "Gamma"), SignLogic.rides(b, s.copy(sortByWait = false, hideClosed = true)).map { it.name })
        assertEquals(
            "Magic Kingdom  ·  Short now: Delta 5 min, Fox 10 min, Alpha 30 min  ·  Next show: Parade at 11:00 AM",
            SignLogic.tickerLine(listOf(b), false, noon),
        )
        assertEquals("", SignLogic.tickerLine(listOf(ParkBoard("q", "Q", "UTC")), false, noon))
        assertEquals(listOf(1, 1, 1, 1), SignLogic.countdownParts(noon + 90_061_000L, noon).toList())
        assertEquals(listOf(0, 0, 0, 0), SignLogic.countdownParts(noon - 5, noon).toList())
        assertEquals("Updated just now", ClockText.ago(noon - 20_000, noon))
        assertEquals("Updated 4 min ago", ClockText.ago(noon - 250_000, noon))
        assertEquals("Wednesday, December 16", ClockText.longDate(noon, ny))
        assertEquals("15:00", ClockText.time(noon, utc, true))
    }

    @Test fun nextOpeningPicksTheSoonestStillAhead() {
        fun park(name: String, open: Long) = ParkBoard(
            name, name, "America/New_York",
            hoursToday = listOf(com.lightwave.wait.core.ParkHoursEntry("OPERATING", "Park hours", open, open + 3_600_000L)),
        )
        val text = SignLogic.nextOpening(listOf(park("A", noon + 7_200_000L), park("B", noon + 3_600_000L), park("C", noon - 1)), noon, false)
        assertEquals("B opens at 11:00 AM", text)
        assertNull(SignLogic.nextOpening(listOf(park("C", noon - 1)), noon, false))
    }

    @Test fun randomMatchesTheAppleApps() {
        // Worked by hand from the Apple code: state = seed &* 0x9E3779B97F4A7C15 | 1, then xorshift.
        fun expected(seed: Long, count: Int): List<Double> {
            var state = java.math.BigInteger.valueOf(seed).multiply(java.math.BigInteger("9E3779B97F4A7C15", 16))
            val mask = java.math.BigInteger.ONE.shiftLeft(64).subtract(java.math.BigInteger.ONE)
            state = state.and(mask).or(java.math.BigInteger.ONE)
            val out = ArrayList<Double>()
            repeat(count) {
                state = state.xor(state.shiftLeft(13)).and(mask)
                state = state.xor(state.shiftRight(7)).and(mask)
                state = state.xor(state.shiftLeft(17)).and(mask)
                out.add(state.mod(java.math.BigInteger.valueOf(1_000_000)).toDouble() / 1_000_000)
            }
            return out
        }
        for (seed in listOf(7L, 31L, 977L, 123_456L)) {
            val r = SeededRandom(seed)
            assertEquals(expected(seed, 50), (1..50).map { r.next() })
        }
    }

    @Test fun mapFitKeepsEveryPinOnScreen() {
        assertEquals(0.5, MapMath.normX(0.0), 1e-12)
        assertEquals(0.5, MapMath.normY(0.0), 1e-12)
        assertTrue(MapMath.normY(60.0) < MapMath.normY(-60.0))
        val pts = listOf(GeoPoint(28.4177, -81.5812), GeoPoint(28.4203, -81.5849), GeoPoint(28.4189, -81.5780), GeoPoint(28.4212, -81.5800))
        val rect = MapMath.bounds(pts)!!
        val w = 1780.0
        val h = 700.0
        val fit = MapMath.fit(rect, w, h)
        assertTrue(fit.zoom in 14..19)
        assertTrue(fit.scale > 0.7 && fit.scale < 1.42)
        for (p in pts) {
            val x = fit.screenX(p.longitude)
            val y = fit.screenY(p.latitude)
            assertTrue("x $x", x > 20 && x < w - 20)
            assertTrue("y $y", y > 20 && y < h - 20)
        }
        val tiles = MapMath.tiles(fit, w, h)
        assertTrue(tiles.isNotEmpty() && tiles.size < 80)
        // Tiles cover the whole view, edge to edge.
        assertTrue(tiles.minOf { it.left } <= 0.0)
        assertTrue(tiles.minOf { it.top } <= 0.0)
        assertTrue(tiles.maxOf { it.left + it.size } >= w)
        assertTrue(tiles.maxOf { it.top + it.size } >= h)
        // One far-off point still fits.
        assertNotNull(MapMath.fit(MapMath.bounds(listOf(GeoPoint(28.0, -81.0)))!!, w, h))
        assertNull(MapMath.bounds(emptyList()))
    }

    @Test fun updateManifest() {
        val sha = "a".repeat(64)
        val info = UpdateInfo.parse("""{"versionCode":12,"versionName":"1.0","sha256":"${sha.uppercase()}","size":1234}""")!!
        assertEquals(UpdateInfo(12, "1.0", sha, 1234), info)
        assertTrue(info.isNewerThan(11))
        assertFalse(info.isNewerThan(12))
        assertNull(UpdateInfo.parse("""{"versionCode":12,"versionName":"1.0","sha256":"abc","size":1234}"""))
        assertNull(UpdateInfo.parse("""{"versionCode":"12","versionName":"1.0","sha256":"$sha","size":1234}"""))
        assertNull(UpdateInfo.parse("<html>Not Found</html>"))
        assertEquals(
            "https://github.com/Coral-coder/WaitSigns-TVOS/releases/download/androidtv/ParkPulse-AndroidTV.json",
            UpdateInfo.url(UpdateInfo.MANIFEST),
        )
        val f = File.createTempFile("ppsum", ".bin")
        f.writeText("abc")
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", UpdateInfo.sha256(f))
        f.delete()
    }

    @Test fun mediaNames() {
        assertEquals("My photo 1", MediaStore.safeStem("../My: photo 1!.JPG"))
        assertEquals("photo", MediaStore.safeStem("???.png"))
        assertEquals("jpg", MediaStore.extension("a.b.JPG"))
        assertEquals("", MediaStore.extension("noext"))
        assertTrue(MediaStore.isPlainName("A.mp4"))
        assertFalse(MediaStore.isPlainName("../A.mp4"))
    }

    @Test fun parkLoopFillsBoardsAndReportsTrouble() {
        val replies = HashMap<String, String>()
        replies["destinations"] = """{"destinations":[{"id":"d","name":"Walt Disney World Resort","slug":"waltdisneyworldresort","parks":[{"id":"p1","name":"Magic Kingdom Park"},{"id":"p2","name":"EPCOT"}]}]}"""
        replies["entity/p1/live"] = liveJson
        replies["entity/p1/schedule"] = """{"timezone":"America/New_York","schedule":[{"date":"2026-12-16","type":"OPERATING","openingTime":"2026-12-16T09:00:00-05:00","closingTime":"2026-12-16T18:00:00-05:00"}]}"""
        replies["entity/p1/children"] = """{"children":[{"id":"r1","location":{"latitude":28.41,"longitude":-81.57}}]}"""
        val asked = ArrayList<String>()
        var now = noon
        val service = ParksService(fetch = { path ->
            synchronized(asked) { asked.add(path) }
            replies[path] ?: throw java.io.IOException("the service answered 503")
        }, clock = { now })
        var refreshed = 0
        service.onRefreshed = { refreshed++ }
        service.cycle(emptyList())
        assertEquals(listOf("p1", "p2"), service.boards.map { it.id })
        val mk = service.boards[0]
        assertEquals("Magic Kingdom Park", mk.name)
        assertEquals("America/New_York", mk.timeZoneId)
        assertEquals(4, mk.rides.size)
        assertEquals(1, mk.hoursToday.size)
        assertNull(mk.error)
        val epcot = service.boards[1]
        assertEquals("EPCOT", epcot.name)
        assertEquals("the service answered 503", epcot.error)
        assertTrue(epcot.rides.isEmpty())
        assertEquals(mapOf("r1" to GeoPoint(28.41, -81.57)), service.places)
        assertEquals(1, refreshed)
        assertEquals(listOf(Pair("p1", "Walt Disney World Resort"), Pair("p2", "Walt Disney World Resort")), service.allParks.map { Pair(it.first.id, it.second) })
        // Three minutes later only live data is asked for again.
        asked.clear()
        now += 180_000
        service.cycle(emptyList())
        assertEquals(listOf("entity/p1/live", "entity/p2/live"), asked.sorted())
        // Picking one park swaps the boards.
        service.cycle(listOf("p2"))
        assertEquals(listOf("p2"), service.boards.map { it.id })
        service.close()

        val down = ParksService(fetch = { throw java.io.IOException("no route to host") }, clock = { now })
        down.cycle(emptyList())
        assertEquals("Couldn't reach the park data service (no route to host)", down.lastError)
        assertTrue(down.boards.isEmpty())
        down.close()
    }
}
