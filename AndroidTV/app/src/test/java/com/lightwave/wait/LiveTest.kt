package com.lightwave.wait

import com.lightwave.wait.core.ParksService
import com.lightwave.wait.core.UpdateInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Checks against the real services, run by the build workflow only (they are skipped anywhere
 * the environment doesn't ask for them): the app's own park code against live park data, and the
 * published release read back the way the app's updater reads it.
 */
class LiveTest {
    @Test fun realParkDataFillsTheBoards() {
        assumeTrue(System.getenv("PP_LIVE") == "1")
        val service = ParksService()
        try {
            service.cycle(emptyList())
            println("LIVE destinations=${service.destinations.size} trouble=${service.lastError}")
            for (b in service.boards) {
                println(
                    "LIVE ${b.name}: zone=${b.timeZoneId} rides=${b.rides.size} " +
                        "withWait=${b.rides.count { it.wait != null }} greetings=${b.greetings.size} " +
                        "shows=${b.showsToday.size} hours=${b.hoursToday.size} error=${b.error}"
                )
            }
            println("LIVE places=${service.places.size}")
            assertNull(service.lastError)
            assertTrue("park list", service.destinations.size > 10)
            assertTrue("default parks", service.boards.isNotEmpty())
            for (b in service.boards) {
                assertNull("${b.name} trouble", b.error)
                assertTrue("${b.name} rides", b.rides.isNotEmpty())
                assertNotNull("${b.name} read time", b.liveUpdated)
            }
            assertTrue("map places", service.places.isNotEmpty())
        } finally {
            service.close()
        }
    }

    @Test fun publishedReleaseReadsBackTheWayTheUpdaterReadsIt() {
        val expected = System.getenv("PP_EXPECT_CODE")?.toIntOrNull()
        assumeTrue(expected != null)
        val info = UpdateInfo.parse(String(get(UpdateInfo.url(UpdateInfo.MANIFEST)), Charsets.UTF_8))
        assertNotNull("release details", info)
        println("LIVE release: code=${info!!.versionCode} name=${info.versionName} size=${info.size}")
        assertEquals(expected, info.versionCode)
        assertTrue(info.isNewerThan(expected!!.toLong() - 1))
        val file = File.createTempFile("parkpulse", ".apk")
        try {
            file.writeBytes(get(UpdateInfo.url(UpdateInfo.APK)))
            assertEquals(info.size, file.length())
            assertEquals(info.sha256, UpdateInfo.sha256(file))
        } finally {
            file.delete()
        }
    }

    private fun get(address: String): ByteArray {
        val conn = URL(address).openConnection() as HttpURLConnection
        try {
            conn.connectTimeout = 20_000
            conn.readTimeout = 60_000
            conn.useCaches = false
            conn.setRequestProperty("Cache-Control", "no-cache")
            assertEquals(address, 200, conn.responseCode)
            return conn.inputStream.use { it.readBytes() }
        } finally {
            conn.disconnect()
        }
    }
}
