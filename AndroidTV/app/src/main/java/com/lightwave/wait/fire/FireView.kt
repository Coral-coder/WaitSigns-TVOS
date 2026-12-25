package com.lightwave.wait.fire

import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Choreographer
import android.view.TextureView
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.math.max
import kotlin.math.min

/** The fire that is burning. It outlives the screen it is on, so leaving and coming back finds it as it was. */
object Hearth {
    private var kept: FireShow? = null

    /** The fire as it was left; [fresh] asks for a lit log if that one has burnt out. */
    fun fire(fresh: Boolean): FireShow {
        val old = kept
        if (old != null && !(fresh && old.pile.isOut)) return old
        return FireShow(System.nanoTime() xor System.currentTimeMillis()).also { kept = it }
    }
}

/**
 * The yule log on screen: draws on its own thread, with its own graphics, and makes its own sound. The fire
 * only burns while it is watched. [unfit] is called on the screen's thread when this TV can't draw it.
 */
class FireView(context: Context, private val fresh: Boolean, private val unfit: () -> Unit) :
    TextureView(context), TextureView.SurfaceTextureListener {

    /** Half speed, and whether the logs carry the brand; both can change while it burns. */
    @Volatile var half = false
    @Volatile var brand = false
    /** False while nobody can see it: it is made ready, then waits. */
    @Volatile var watched = false
        set(value) {
            field = value
            worker?.wake()
        }
    /** True once there is a picture. */
    @Volatile var lit = false
        private set

    private var worker: Worker? = null
    private var opened = false
    private val tosses = ConcurrentLinkedQueue<Double>()
    private val main = Handler(Looper.getMainLooper())

    init {
        isOpaque = true
        surfaceTextureListener = this
        isFocusable = false
    }

    /** Throws a log on, harder for more [power] (0...1). With three on already nothing happens. */
    fun toss(power: Double) { if (watched && lit) tosses.add(power) }

    override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
        worker = Worker(surface).also { it.start() }
    }

    override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {}
    override fun onSurfaceTextureUpdated(surface: SurfaceTexture) {}

    override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean {
        // The worker lets go of the surface itself, once it has stopped drawing on it.
        worker?.finish()
        worker = null
        lit = false
        return false
    }

    private inner class Worker(private val surface: SurfaceTexture) : Thread("yule-log") {
        @Volatile private var going = true
        private var looper: Looper? = null
        private var handler: Handler? = null
        private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
        private var glContext: EGLContext = EGL14.EGL_NO_CONTEXT
        private var canvas: EGLSurface = EGL14.EGL_NO_SURFACE
        private var config: EGLConfig? = null
        private val assets = context.applicationContext.assets
        private val renderer = FireRenderer(
            { name -> assets.open("fire/$name").use { it.readBytes().toString(Charsets.UTF_8) } },
            { name -> picture(name) },
            listens = Build.VERSION.SDK_INT >= 24,
        )
        private val sound = FireSound(assets)
        private lateinit var show: FireShow
        private var level = 0
        private var small = false
        private var wide = 0
        private var high = 0
        private var clock: Choreographer? = null
        private var before = 0L
        private var began = 0L
        private var asked = false
        private var sounding = false
        private var drawn = 0
        private val pace = Pace()
        private val previous = newest

        init { newest = this }

        fun wake() { handler?.post { ask() } }

        fun finish() {
            going = false
            // Left early is not the same as brought down.
            context.getSharedPreferences("yulelog", Context.MODE_PRIVATE).edit().remove(TRYING).apply()
            handler?.post { looper?.quit() }
        }

        private fun picture(name: String): Pixels {
            val o = BitmapFactory.Options()
            // A TV with little memory, or a small picture, has no use for the finest bark.
            if (small) o.inSampleSize = 2
            val b = assets.open("fire/$name.jpg").use { BitmapFactory.decodeStream(it, null, o) } ?: throw FireRenderer.Unfit(name)
            val row = IntArray(b.width)
            val out = ByteBuffer.allocateDirect(b.width * b.height * 3)
            val line = ByteArray(b.width * 3)
            for (y in 0 until b.height) {
                b.getPixels(row, 0, b.width, 0, y, b.width, 1)
                for (x in row.indices) {
                    val p = row[x]
                    line[x * 3] = (p shr 16).toByte()
                    line[x * 3 + 1] = (p shr 8).toByte()
                    line[x * 3 + 2] = p.toByte()
                }
                out.put(line)
            }
            out.flip()
            val r = Pixels(b.width, b.height, out)
            b.recycle()
            return r
        }

        override fun run() {
            Looper.prepare()
            looper = Looper.myLooper()
            handler = Handler(looper!!)
            var ready = false
            try {
                // One fire, one hand on it: the thread before this one has to have let go.
                previous?.join(4000)
                open()
                show = Hearth.fire(fresh && !opened)
                opened = true
                choose()
                ready = going
            } catch (e: Exception) {
                fail()
            } catch (e: OutOfMemoryError) {
                fail()
            }
            if (ready) {
                clock = Choreographer.getInstance()
                ask()
                if (going) Looper.loop()
            }
            sound.stop()
            close()
            surface.release()
            if (newest === this) newest = null
        }

        private fun fail() {
            if (going) main.post { unfit() }
        }

        private fun open() {
            display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val v = IntArray(2)
            if (!EGL14.eglInitialize(display, v, 0, v, 1)) throw FireRenderer.Unfit("display")
            val want = intArrayOf(
                EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
                EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_DEPTH_SIZE, 0, EGL14.EGL_NONE,
            )
            val found = arrayOfNulls<EGLConfig>(1)
            val n = IntArray(1)
            if (!EGL14.eglChooseConfig(display, want, 0, found, 0, 1, n, 0) || n[0] == 0) throw FireRenderer.Unfit("config")
            config = found[0]
            glContext = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
            if (glContext == EGL14.EGL_NO_CONTEXT) throw FireRenderer.Unfit("context")
        }

        /** Points the drawing at the surface, [w] x [h] of them. */
        private fun aim(w: Int, h: Int) {
            if (w == wide && h == high) return
            if (canvas != EGL14.EGL_NO_SURFACE) {
                EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                EGL14.eglDestroySurface(display, canvas)
            }
            surface.setDefaultBufferSize(w, h)
            canvas = EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
            if (canvas == EGL14.EGL_NO_SURFACE || !EGL14.eglMakeCurrent(display, canvas, canvas, glContext)) throw FireRenderer.Unfit("surface")
            wide = w
            high = h
        }

        /** Finds the finest picture this TV can draw in time, by trying it. */
        private fun choose() {
            // Starts in the middle; one that turns out to have time to spare moves up.
            val saved = context.getSharedPreferences("yulelog", Context.MODE_PRIVATE)
            // Should this TV's graphics bring the whole app down, twice running, it isn't tried again.
            val tries = saved.getInt(TRYING, 0)
            if (tries >= 2) throw FireRenderer.Unfit("tried")
            saved.edit().putInt(TRYING, tries + 1).commit()
            level = saved.getInt("detail", FIRST).coerceIn(0, Detail.ALL.size - 1)
            small = level >= 4 || (context.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager).isLowRamDevice
            aim(Detail.ALL[level].outW, Detail.ALL[level].outH)
            renderer.start(Detail.ALL[level])
            if (!saved.contains("detail")) {
                var best = level
                var cost = cost()
                // Up while there is room, down while there isn't.
                while (going && best > 0 && cost * Detail.ALL[best - 1].weight / Detail.ALL[best].weight < room(best - 1) * 0.62) { best -= 1; cost = cost * Detail.ALL[best].weight / Detail.ALL[best + 1].weight }
                while (going && best < Detail.ALL.size - 1 && cost > room(best) * 0.75) { best += 1; cost = cost * Detail.ALL[best].weight / Detail.ALL[best - 1].weight }
                turn(best)
                saved.edit().putInt("detail", best).apply()
            }
            // Lets it catch before it is first seen.
            for (i in 0 until 24) if (going) frame(1.0 / 30, System.nanoTime(), quiet = true)
            android.opengl.GLES30.glFinish()
        }

        private fun room(i: Int) = 1.0 / Detail.ALL[i].fps

        private fun turn(to: Int) {
            level = to
            val d = Detail.ALL[to]
            aim(d.outW, d.outH)
            renderer.use(d)
        }

        private fun cost(): Double {
            for (i in 0 until 3) frame(1.0 / 30, System.nanoTime(), quiet = true)
            android.opengl.GLES30.glFinish()
            val t = System.nanoTime()
            for (i in 0 until 6) frame(1.0 / 30, System.nanoTime(), quiet = true, tend = false)
            android.opengl.GLES30.glFinish()
            return (System.nanoTime() - t) / 6e9
        }

        private fun ask() {
            if (asked || !going || clock == null) return
            if (!watched && lit) {
                // Ready, and nobody looking: wait to be woken.
                quiet()
                before = 0L
                return
            }
            asked = true
            clock!!.postFrameCallback { t -> asked = false; tick(t) }
        }

        private fun quiet() {
            if (sounding) { sounding = false; sound.stop() }
        }

        private fun tick(at: Long) {
            if (!going) return
            val gap = 1_000_000_000L / Detail.ALL[level].fps
            // Every second beat of a 60 Hz screen at 30 frames a second.
            if (before != 0L && at - before < gap - 4_000_000L) { ask(); return }
            val dt = if (before == 0L) gap / 1e9 else min(0.10, (at - before) / 1e9)
            before = at
            if (watched && !sounding) { sounding = true; sound.start() }
            try {
                val spent = frame(dt, at, quiet = false)
                val to = pace.after(spent, dt, 1.0 / Detail.ALL[level].fps, level)
                if (to != level) turn(to)
            } catch (e: Exception) {
                fail()
                return
            }
            drawn += 1
            if (drawn == 90) context.getSharedPreferences("yulelog", Context.MODE_PRIVATE).edit().remove(TRYING).apply()
            if (!lit) {
                lit = true
                main.post { onLit?.invoke() }
            }
            ask()
        }

        private fun frame(dt: Double, at: Long, quiet: Boolean, tend: Boolean = true): Double {
            if (began == 0L) began = at
            val speed = if (half) 0.5 else 1.0
            // What is drawn now reaches the screen about three beats from now.
            val seen = at + SCREEN_DELAY
            if (!quiet) {
                show.lead = max(0.25, sound.delay + 0.14)
                while (true) show.toss(tosses.poll() ?: break, speed)
                show.advance(dt, speed)
                for (c in show.cues) sound.play(c, seen + (c.wait * 1e9).toLong())
                show.cues.clear()
                sound.roar(renderer.strength)
            }
            val started = System.nanoTime()
            if (tend) renderer.tend(show, brand, Detail.ALL[level].let { (if (it.fps > 30) 0.0035 else 0.008) })
            renderer.draw(show, dt * speed, (at - began) / 1e9, 0, wide, high)
            if (!quiet && !EGL14.eglSwapBuffers(display, canvas) && going) throw FireRenderer.Unfit("swap ${EGL14.eglGetError()}")
            return (System.nanoTime() - started) / 1e9
        }

        private fun close() {
            try {
                if (canvas != EGL14.EGL_NO_SURFACE) renderer.release()
            } catch (e: Exception) {
                // Going away with its context regardless.
            }
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            if (canvas != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, canvas)
            if (glContext != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, glContext)
            EGL14.eglReleaseThread()
        }
    }

    /** Called on the screen's thread once the first picture is up. */
    var onLit: (() -> Unit)? = null

    companion object {
        private const val FIRST = 2
        private const val TRYING = "trying.1"
        private var newest: Thread? = null
        private const val SCREEN_DELAY = 45_000_000L
    }
}

/**
 * Watches whether the TV keeps up, over hours if need be: a TV that gets warm and slows down is given a
 * lighter picture rather than a jerky one. It only ever goes down, so it can't swing back and forth.
 */
class Pace {
    private var late = 0
    private var count = 0

    /** The level to use after a frame that came [gap] seconds after the last, with [want] between them. */
    fun after(spent: Double, gap: Double, want: Double, level: Int): Int {
        count += 1
        if (gap > want * 1.45 || spent > want * 1.3) late += 1
        if (count < 150) return level
        val bad = late > count / 5
        count = 0
        late = 0
        return if (bad && level < Detail.ALL.size - 1) level + 1 else level
    }
}
