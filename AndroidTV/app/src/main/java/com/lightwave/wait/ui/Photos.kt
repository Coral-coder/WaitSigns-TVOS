package com.lightwave.wait.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.io.File
import java.util.concurrent.Executors

/** Opens the photos sent from the phone, off the screen's thread, at a size the TV can hold. */
class Photos(private val fileFor: (String) -> File, private val onLoaded: () -> Unit) {
    class Shot(val full: Bitmap, val soft: Bitmap)

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "photos").also { it.isDaemon = true } }
    private val ready = LinkedHashMap<String, Shot?>()
    private val loading = HashSet<String>()

    /** The photo if it is open already; otherwise starts opening it and answers null for now. */
    fun get(name: String, maxWidth: Int, maxHeight: Int): Shot? {
        if (ready.containsKey(name)) return ready[name]
        if (loading.add(name)) {
            val file = fileFor(name)
            worker.execute {
                val shot = try {
                    decode(file, maxWidth, maxHeight)?.let { full ->
                        // A tiny copy, stretched over the screen, stands in for a blurred backdrop.
                        val w = 24
                        val h = maxOf(1, Math.round(24f * full.height / maxOf(1, full.width)))
                        Shot(full, Bitmap.createScaledBitmap(full, w, h, true))
                    }
                } catch (e: Throwable) {
                    null
                }
                main.post {
                    loading.remove(name)
                    ready[name] = shot
                    while (ready.size > 3) ready.remove(ready.keys.first())
                    onLoaded()
                }
            }
        }
        return null
    }

    /** Drops what is held (a photo was replaced or deleted). */
    fun forget(keep: Set<String>) {
        ready.keys.retainAll(keep)
    }

    companion object {
        /** True when this TV can open the picture at all (a quick look at its header). */
        fun canOpen(file: File): Boolean = try {
            val o = BitmapFactory.Options()
            o.inJustDecodeBounds = true
            BitmapFactory.decodeFile(file.path, o)
            o.outWidth > 0 && o.outHeight > 0
        } catch (e: Throwable) {
            false
        }

        private fun sample(w: Int, h: Int, maxWidth: Int, maxHeight: Int): Int {
            var s = 1
            while (w / (s * 2) >= maxWidth || h / (s * 2) >= maxHeight) s *= 2
            return s
        }

        fun decode(file: File, maxWidth: Int, maxHeight: Int): Bitmap? {
            if (Build.VERSION.SDK_INT >= 28) {
                try {
                    return ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                        decoder.setTargetSampleSize(sample(info.size.width, info.size.height, maxWidth, maxHeight))
                    }
                } catch (e: Exception) {
                    // Fall through to the older reader.
                }
            }
            val bounds = BitmapFactory.Options()
            bounds.inJustDecodeBounds = true
            BitmapFactory.decodeFile(file.path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            val o = BitmapFactory.Options()
            o.inSampleSize = sample(bounds.outWidth, bounds.outHeight, maxWidth, maxHeight)
            val raw = BitmapFactory.decodeFile(file.path, o) ?: return null
            val turn = try {
                when (ExifInterface(file.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
            } catch (e: Exception) {
                0f
            }
            if (turn == 0f) return raw
            val m = Matrix()
            m.postRotate(turn)
            return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true)
        }
    }
}
