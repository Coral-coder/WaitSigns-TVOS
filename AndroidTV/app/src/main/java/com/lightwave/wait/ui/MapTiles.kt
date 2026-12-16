package com.lightwave.wait.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Map pictures for the park map, from OpenStreetMap's tile server. Each tile is kept on the TV for
 * a month so the server is asked as little as possible, and at most two are fetched at a time.
 */
class MapTiles(private val dir: File, private val userAgent: String, private val onLoaded: () -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newFixedThreadPool(2) { r -> Thread(r, "map-tiles").also { it.isDaemon = true } }
    private val memory = LruCache<String, Bitmap>(64)
    private val loading = HashSet<String>()
    private val failedAt = HashMap<String, Long>()

    /** The tile if it is in memory; otherwise starts loading it and answers null for now. */
    fun get(zoom: Int, x: Int, y: Int): Bitmap? {
        val key = "$zoom/$x/$y"
        memory.get(key)?.let { return it }
        val failed = failedAt[key]
        if (failed != null && System.currentTimeMillis() - failed < RETRY_MS) return null
        if (loading.add(key)) {
            pool.execute {
                val bitmap = try { load(zoom, x, y) } catch (e: Throwable) { null }
                main.post {
                    loading.remove(key)
                    if (bitmap != null) {
                        memory.put(key, bitmap)
                        failedAt.remove(key)
                        onLoaded()
                    } else {
                        failedAt[key] = System.currentTimeMillis()
                    }
                }
            }
        }
        return null
    }

    private fun load(zoom: Int, x: Int, y: Int): Bitmap? {
        val file = File(dir, "$zoom-$x-$y.png")
        val fresh = file.isFile && System.currentTimeMillis() - file.lastModified() < KEEP_MS
        if (fresh) BitmapFactory.decodeFile(file.path)?.let { return it }
        val bytes = try { fetch(zoom, x, y) } catch (e: Exception) { null }
        if (bytes != null) {
            val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            if (bitmap != null) {
                try {
                    dir.mkdirs()
                    val temp = File(dir, file.name + ".tmp")
                    FileOutputStream(temp).use { it.write(bytes) }
                    if (!temp.renameTo(file)) temp.delete()
                } catch (e: Exception) {
                    // Showing the tile matters more than keeping it.
                }
                return bitmap
            }
        }
        // The server can't be reached: an old copy is better than a hole in the map.
        return if (file.isFile) BitmapFactory.decodeFile(file.path) else null
    }

    private fun fetch(zoom: Int, x: Int, y: Int): ByteArray? {
        val conn = URL("https://tile.openstreetmap.org/$zoom/$x/$y.png").openConnection() as HttpURLConnection
        try {
            conn.connectTimeout = 15_000
            conn.readTimeout = 20_000
            conn.setRequestProperty("User-Agent", userAgent)
            if (conn.responseCode != 200) return null
            return conn.inputStream.use { it.readBytes() }
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        private const val KEEP_MS = 30L * 24 * 3_600_000
        private const val RETRY_MS = 60_000L
    }
}
