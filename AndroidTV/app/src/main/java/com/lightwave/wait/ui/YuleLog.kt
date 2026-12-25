package com.lightwave.wait.ui

import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.SystemClock
import com.lightwave.wait.core.FireSim
import com.lightwave.wait.core.SeededRandom
import kotlin.math.floor
import kotlin.math.sin

/** Pictures for the Christmas look and the yule log, drawn by Art/christmas_art.py and kept in the app. */
object ChristmasArt {
    /** Null when the picture can't be opened (a TV short of memory, say); the caller draws without it. */
    fun load(assets: AssetManager, name: String): Bitmap? = try {
        assets.open("christmas/$name").use { BitmapFactory.decodeStream(it) }
    } catch (e: Exception) {
        null
    } catch (e: OutOfMemoryError) {
        null
    }
}

/**
 * The yule log, full screen. The flames are worked out on their own thread and only while the log is
 * on screen; the pictures behind them are let go when it isn't.
 */
class YuleLog(private val assets: AssetManager, private val ready: () -> Unit) {
    private val lock = Object()
    private var worker: Thread? = null
    @Volatile private var hearth: Bitmap? = null
    @Volatile private var logs: Bitmap? = null

    // The newest flames, handed from the worker to the screen under the lock.
    private val fresh = IntArray(FireSim.OUT_W * FireSim.OUT_H)
    private var isFresh = false
    private var strength = 0f
    private var fire: Bitmap? = null
    private var light = 0f

    private val picture = Paint(Paint.FILTER_BITMAP_FLAG)
    private val flame = Paint(Paint.FILTER_BITMAP_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.SCREEN) }
    private val spark = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.SCREEN) }
    private val shade = Paint()
    private val glow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.SCREEN)
        shader = RadialGradient(
            960f, 700f, 900f,
            intArrayOf(Color.rgb(150, 62, 16), Color.rgb(62, 21, 5), Color.BLACK), floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP,
        )
    }
    private val box = RectF()

    /** Keeps the fire burning while [on]; puts it out and frees the pictures otherwise. */
    fun burn(on: Boolean) {
        val going = worker
        if (on && going == null) {
            worker = Thread({ work() }, "yule-log").also {
                it.isDaemon = true
                it.priority = Thread.NORM_PRIORITY - 1
                it.start()
            }
        } else if (!on && going != null) {
            worker = null
            going.interrupt()
            hearth = null
            logs = null
            fire = null
        }
    }

    private fun work() {
        val me = Thread.currentThread()
        val h = hearth ?: ChristmasArt.load(assets, "hearth.jpg")
        val l = logs ?: ChristmasArt.load(assets, "logs.png")
        if (worker !== me) return
        hearth = h
        logs = l
        val sim = FireSim(SystemClock.uptimeMillis() * 2 + 1)
        // Let it catch before it is first seen.
        for (i in 0 until 90) {
            if (worker !== me) return
            sim.step()
        }
        val out = IntArray(fresh.size)
        var first = true
        while (worker === me) {
            val began = SystemClock.uptimeMillis()
            sim.step()
            sim.paint(out)
            synchronized(lock) {
                System.arraycopy(out, 0, fresh, 0, out.size)
                strength = sim.strength
                isFresh = true
            }
            if (first) {
                first = false
                ready()
            }
            // Thirty steps a second, and never more than about half of one core on a slow TV.
            val took = SystemClock.uptimeMillis() - began
            try {
                Thread.sleep(maxOf(FRAME_MS - took, took, 1L))
            } catch (e: InterruptedException) {
                return
            }
        }
    }

    /** Draws the scene over a screen of [w] x [h] sign units. [t] is seconds, for the slow movements. */
    fun draw(c: Canvas, w: Float, h: Float, t: Double) {
        var bitmap = fire
        synchronized(lock) {
            if (isFresh) {
                if (bitmap == null) bitmap = Bitmap.createBitmap(FireSim.OUT_W, FireSim.OUT_H, Bitmap.Config.ARGB_8888)
                bitmap!!.setPixels(fresh, 0, FireSim.OUT_W, 0, 0, FireSim.OUT_W, FireSim.OUT_H)
                isFresh = false
                light = strength
            }
        }
        fire = bitmap

        c.save()
        c.clipRect(0f, 0f, w, h)
        c.drawColor(Color.BLACK)
        // The picture is 1920 x 1080 and covers the screen with a little to spare, so it can wander a
        // few pixels: nothing bright stays on the same spot of the panel for hours.
        val fit = maxOf(w / 1920f, h / 1080f) * 1.035f
        c.translate(w / 2 + (sin(t / 37) * 26).toFloat(), h / 2 + (sin(t / 53 + 1) * 13).toFloat())
        c.scale(fit, fit)
        c.translate(-960f, -540f)

        val flicker = (light * 0.8 + 0.10 + 0.05 * sin(t * 9.1) * sin(t * 5.3) + 0.04 * sin(t * 15.7)).coerceIn(0.0, 1.0)
        hearth?.let { c.drawBitmap(it, null, full, picture) }
        shade.color = Color.argb(((1 - flicker) * 105).toInt(), 0, 0, 0)
        c.drawRect(full, shade)
        glow.alpha = (flicker * 215).toInt()
        c.drawRect(full, glow)
        bitmap?.let {
            box.set(BACK_LEFT, BACK_TOP, BACK_LEFT + BACK_W, BACK_TOP + BACK_H)
            flame.alpha = 255
            c.drawBitmap(it, null, box, flame)
        }
        logs?.let { c.drawBitmap(it, null, full, picture) }
        bitmap?.let {
            // The same fire, mirrored and lower, licks up in front of the logs.
            c.save()
            c.scale(-1f, 1f, 960f, 0f)
            box.set(420f, 470f, 1500f, 900f)
            flame.alpha = 190
            c.drawBitmap(it, null, box, flame)
            c.restore()
        }
        sparks(c, t)
        c.restore()
    }

    /** A few sparks that lift off, waver and go out. */
    private fun sparks(c: Canvas, t: Double) {
        for (slot in 0 until 12) {
            val period = 3.1 + slot * 0.43
            val shifted = t + slot * 1.7
            val cycle = floor(shifted / period)
            val rng = SeededRandom(cycle.toLong() * 53 + slot * 911L + 5)
            val life = 1.3 + rng.next() * 1.5
            val age = shifted - cycle * period
            if (rng.next() < 0.35 || age >= life) continue
            val q = age / life
            val lean = (rng.next() - 0.5) * 220
            val wave = 3 + rng.next() * 4
            val x = 960 + (rng.next() - 0.5) * 640 + lean * q + sin(age * wave + slot) * 16 * q
            val y = 720 - (260 + rng.next() * 330) * (1 - (1 - q) * (1 - q))
            val fade = 1 - q
            spark.color = Color.rgb((255 * minOf(1.0, fade * 1.6)).toInt(), (170 * fade).toInt(), (60 * fade * fade).toInt())
            c.drawCircle(x.toFloat(), y.toFloat(), (1.6 + 1.8 * fade).toFloat(), spark)
        }
    }

    companion object {
        /** How often the flames move on, in milliseconds. */
        const val FRAME_MS = 33L
        private val full = RectF(0f, 0f, 1920f, 1080f)
        private const val BACK_LEFT = 280f
        private const val BACK_TOP = -100f
        private const val BACK_W = 1360f
        private const val BACK_H = 900f
    }
}
