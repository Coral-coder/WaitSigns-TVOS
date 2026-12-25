package com.lightwave.wait.fire

import android.annotation.TargetApi
import android.opengl.GLES30 as GL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** How finely the fire is worked out. The TV picks the finest one it can keep up with. */
class Detail(
    val flameW: Int, val flameH: Int, val airW: Int, val airH: Int, val rounds: Int,
    val outW: Int, val outH: Int, val look: Float, val fps: Int, val parts: Int,
) {
    /** Roughly how much work a frame is. */
    val weight: Double get() = parts * (3.0 * flameW * flameH * 3 + airW * airH * 3.0 * (rounds + 6)) + outW * outH * 2.2

    companion object {
        val ALL = arrayOf(
            Detail(640, 480, 192, 144, 24, 1920, 1080, 46f, 60, 1),
            Detail(560, 420, 176, 132, 22, 1920, 1080, 44f, 30, 2),
            Detail(480, 360, 160, 120, 20, 1920, 1080, 42f, 30, 2),
            Detail(400, 300, 144, 108, 18, 1600, 900, 38f, 30, 2),
            Detail(320, 240, 120, 90, 16, 1280, 720, 34f, 30, 2),
            Detail(256, 192, 96, 72, 14, 960, 540, 30f, 30, 2),
        )
    }
}

/** A picture ready for the graphics chip: [w] x [h], three bytes a point, top row first. */
class Pixels(val w: Int, val h: Int, val rgb: ByteBuffer)

/**
 * Draws the yule log with OpenGL ES 3. The flames are a real simulation of burning gas in three sheets, one
 * behind, one between and one before the logs. The logs, bricks and coals are solid shapes looked at ray by
 * ray; that is slow, so it is done a strip at a time and kept, along with how each part of the fire would
 * light it, and every frame is lit afresh from the flames of that moment.
 *
 * Every call must come from the one thread that holds the drawing surface. [listens] is whether this Android can
 * hand back how bright the flames are without stopping to wait for it (7.0 and later).
 */
class FireRenderer(private val source: (String) -> String, private val picture: (String) -> Pixels, private val listens: Boolean) {
    /** Thrown when this TV's graphics can't do it. */
    class Unfit(what: String) : Exception(what)

    private class Tex(val id: Int, val w: Int, val h: Int, val fbo: Int)
    private class Pair2(var a: Tex, var b: Tex) { fun flip() { val t = a; a = b; b = t } }
    private inner class Pass(val name: String, textures: Int = 0) {
        val id = link(if (name == "spark") "spark.vert" else "full.vert", "$name.frag")
        init {
            // Each picture a pass reads keeps its own place, in the order the pass lists them.
            GL.glUseProgram(id)
            for ((block, at) in arrayOf("Frame" to 0, "Pile" to 1, "Pops" to 2)) {
                val i = GL.glGetUniformBlockIndex(id, block)
                if (i != GL.GL_INVALID_INDEX) GL.glUniformBlockBinding(id, i, at)
            }
        }
        private val places = HashMap<String, Int>()
        fun use(vararg tex: Any) {
            GL.glUseProgram(id)
            var unit = 0
            var i = 0
            while (i < tex.size) {
                val n = tex[i] as String
                val at = places.getOrPut(n) { GL.glGetUniformLocation(id, n) }
                if (at >= 0) {
                    GL.glActiveTexture(GL.GL_TEXTURE0 + unit)
                    GL.glBindTexture(GL.GL_TEXTURE_2D, (tex[i + 1] as? Tex)?.id ?: tex[i + 1] as Int)
                    GL.glUniform1i(at, unit)
                    unit += 1
                }
                i += 2
            }
        }
    }

    lateinit var detail: Detail
        private set
    private val passes = HashMap<String, Pass>()
    private val made = ArrayList<Tex>()
    private val simMade = ArrayList<Tex>()
    private val surfaces = HashMap<String, Int>()
    private var barkWide = 1024
    private var vao = 0
    private val blocks = IntArray(3)
    private val frame = floats(16)
    private val pileOut = FloatArray(Pile.FLOATS)
    private val popsOut = FloatArray(FireShow.FLOATS)
    private val pileBuf = floats(Pile.FLOATS)
    private val popsBuf = floats(FireShow.FLOATS)
    private var popCount = 0

    private lateinit var air: Array<Pair2>
    private lateinit var flame: Array<Pair2>
    private lateinit var push: Array<Pair2>
    private lateinit var swell: Tex
    private lateinit var glow: Pair2
    private lateinit var blur: Pair2
    private lateinit var light: Pair2
    private lateinit var wood: Tex

    /** The room as it is shown, and the one being drawn: colour, two of light, what stands in front. */
    private class Room(val tex: IntArray, val fbo: Int)
    private lateinit var shown: Room
    private lateinit var next: Room
    private var roomW = 0
    private var roomH = 0

    private var seconds = 0.0
    private val seed = 3.7f
    /** How strongly the flames burn, for their sound; a frame or two old. */
    var strength = 0f
        private set
    private var reader = 0
    private var readSync = 0L

    private fun floats(n: Int): FloatBuffer = ByteBuffer.allocateDirect(n * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()

    // Setting up

    private fun text(name: String): String {
        var s = source(name)
        for (part in arrayOf("common", "pile", "pops")) if (s.contains("//#$part")) s = s.replace("//#$part", source("$part.glsl"))
        return s
    }

    private fun shader(kind: Int, name: String): Int {
        val id = GL.glCreateShader(kind)
        GL.glShaderSource(id, text(name))
        GL.glCompileShader(id)
        val ok = IntArray(1)
        GL.glGetShaderiv(id, GL.GL_COMPILE_STATUS, ok, 0)
        if (ok[0] == 0) throw Unfit("$name: ${GL.glGetShaderInfoLog(id)}")
        return id
    }

    private fun link(vert: String, frag: String): Int {
        val v = shader(GL.GL_VERTEX_SHADER, vert)
        val f = shader(GL.GL_FRAGMENT_SHADER, frag)
        val id = GL.glCreateProgram()
        GL.glAttachShader(id, v)
        GL.glAttachShader(id, f)
        GL.glLinkProgram(id)
        val ok = IntArray(1)
        GL.glGetProgramiv(id, GL.GL_LINK_STATUS, ok, 0)
        GL.glDeleteShader(v)
        GL.glDeleteShader(f)
        if (ok[0] == 0) throw Unfit("$frag: ${GL.glGetProgramInfoLog(id)}")
        return id
    }

    private fun texture(w: Int, h: Int, format: Int, wrap: Int = GL.GL_CLAMP_TO_EDGE, levels: Int = 1): Int {
        val t = IntArray(1)
        GL.glGenTextures(1, t, 0)
        GL.glBindTexture(GL.GL_TEXTURE_2D, t[0])
        GL.glTexStorage2D(GL.GL_TEXTURE_2D, levels, format, w, h)
        GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_MIN_FILTER, if (levels > 1) GL.GL_LINEAR_MIPMAP_LINEAR else GL.GL_LINEAR)
        GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_MAG_FILTER, GL.GL_LINEAR)
        GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_WRAP_S, wrap)
        GL.glTexParameteri(GL.GL_TEXTURE_2D, GL.GL_TEXTURE_WRAP_T, wrap)
        return t[0]
    }

    private fun canvas(ids: IntArray): Int {
        val f = IntArray(1)
        GL.glGenFramebuffers(1, f, 0)
        GL.glBindFramebuffer(GL.GL_FRAMEBUFFER, f[0])
        for (i in ids.indices) GL.glFramebufferTexture2D(GL.GL_FRAMEBUFFER, GL.GL_COLOR_ATTACHMENT0 + i, GL.GL_TEXTURE_2D, ids[i], 0)
        GL.glDrawBuffers(ids.size, IntArray(ids.size) { GL.GL_COLOR_ATTACHMENT0 + it }, 0)
        val state = GL.glCheckFramebufferStatus(GL.GL_FRAMEBUFFER)
        if (state != GL.GL_FRAMEBUFFER_COMPLETE) throw Unfit("canvas $state")
        GL.glClearColor(0f, 0f, 0f, 0f)
        GL.glClear(GL.GL_COLOR_BUFFER_BIT)
        return f[0]
    }

    private fun target(w: Int, h: Int, format: Int, into: ArrayList<Tex> = made): Tex {
        val id = texture(w, h, format)
        return Tex(id, w, h, canvas(intArrayOf(id))).also { into.add(it) }
    }

    private fun drop(list: ArrayList<Tex>) {
        for (t in list) {
            GL.glDeleteFramebuffers(1, intArrayOf(t.fbo), 0)
            GL.glDeleteTextures(1, intArrayOf(t.id), 0)
        }
        list.clear()
    }

    /** Makes everything ready. Throws [Unfit] when this TV can't draw it. */
    fun start(level: Detail) {
        val v = IntArray(1)
        GL.glGenVertexArrays(1, v, 0)
        vao = v[0]
        GL.glBindVertexArray(vao)
        GL.glDisable(GL.GL_DITHER)
        GL.glGenBuffers(3, blocks, 0)
        for ((i, size) in intArrayOf(16, Pile.FLOATS, FireShow.FLOATS).withIndex()) {
            GL.glBindBuffer(GL.GL_UNIFORM_BUFFER, blocks[i])
            GL.glBufferData(GL.GL_UNIFORM_BUFFER, size * 4, null, GL.GL_DYNAMIC_DRAW)
            GL.glBindBufferBase(GL.GL_UNIFORM_BUFFER, i, blocks[i])
        }
        for (n in arrayOf("push", "swell", "press", "settle", "burn", "glow", "blur", "light", "scene", "spark", "room", "wood", "copy", "keep")) passes[n] = Pass(n)
        for ((name, file) in SURFACES) {
            val p = picture(file)
            val levels = floor(log2(max(p.w, p.h).toFloat())).toInt() + 1
            val id = texture(p.w, p.h, GL.GL_RGB8, GL.GL_REPEAT, levels)
            GL.glPixelStorei(GL.GL_UNPACK_ALIGNMENT, 1)
            GL.glTexSubImage2D(GL.GL_TEXTURE_2D, 0, 0, 0, p.w, p.h, GL.GL_RGB, GL.GL_UNSIGNED_BYTE, p.rgb)
            GL.glGenerateMipmap(GL.GL_TEXTURE_2D)
            surfaces[name] = id
            if (file == "bark") barkWide = p.w
        }
        glow = Pair2(target(160, 120, GL.GL_RGBA16F), target(160, 120, GL.GL_RGBA16F))
        blur = Pair2(target(160, 120, GL.GL_RGBA16F), target(160, 120, GL.GL_RGBA16F))
        light = Pair2(target(4, 1, GL.GL_RGBA16F), target(4, 1, GL.GL_RGBA16F))
        wood = target(320, 240, GL.GL_RGBA8)
        val b = IntArray(1)
        GL.glGenBuffers(1, b, 0)
        reader = b[0]
        GL.glBindBuffer(GL.GL_PIXEL_PACK_BUFFER, reader)
        GL.glBufferData(GL.GL_PIXEL_PACK_BUFFER, 4 * 16, null, GL.GL_STREAM_READ)
        GL.glBindBuffer(GL.GL_PIXEL_PACK_BUFFER, 0)
        use(level)
        val e = GL.glGetError()
        if (e == GL.GL_OUT_OF_MEMORY) throw Unfit("memory")
    }

    /** Goes over to [level], keeping the fire that is burning. */
    fun use(level: Detail) {
        detail = level
        val old = ArrayList(simMade)
        val oldAir = if (old.isEmpty()) null else air
        val oldFlame = if (old.isEmpty()) null else flame
        simMade.clear()
        fun two(w: Int, h: Int, f: Int) = Pair2(target(w, h, f, simMade), target(w, h, f, simMade))
        air = Array(SHEETS) { two(level.airW, level.airH, GL.GL_RG16F) }
        push = Array(SHEETS) { two(level.airW, level.airH, GL.GL_RG16F) }
        flame = Array(SHEETS) { two(level.flameW, level.flameH, GL.GL_RG16F) }
        swell = target(level.airW, level.airH, GL.GL_RG16F, simMade)
        if (oldAir != null && oldFlame != null) for (k in 0 until SHEETS) {
            GL.glDisable(GL.GL_BLEND)
            run("copy", air[k].a, "srcTex", oldAir[k].a)
            run("copy", flame[k].a, "srcTex", oldFlame[k].a)
        }
        drop(old)
        if (roomW != level.outW || roomH != level.outH) {
            if (roomW > 0) { drop(shown); drop(next) }
            roomW = level.outW
            roomH = level.outH
            shown = room()
            next = room()
            bakeNow()
        }
    }

    private fun room(): Room {
        val t = IntArray(4) { texture(roomW, roomH, GL.GL_RGBA8) }
        return Room(t, canvas(t))
    }

    private fun drop(r: Room) {
        GL.glDeleteFramebuffers(1, intArrayOf(r.fbo), 0)
        GL.glDeleteTextures(4, r.tex, 0)
    }

    // Drawing

    private fun send(block: Int, data: FloatBuffer, from: FloatArray) {
        data.clear()
        data.put(from)
        data.flip()
        GL.glBindBuffer(GL.GL_UNIFORM_BUFFER, blocks[block])
        GL.glBufferSubData(GL.GL_UNIFORM_BUFFER, 0, from.size * 4, data)
    }

    private val f16 = FloatArray(16)
    private fun frame(gx: Float, gy: Float, fx: Float, fy: Float, dt: Double, sheet: Int, vx: Float = 0f, vy: Float = 0f, scale: Float = 1f) {
        val f = f16
        f[0] = gx; f[1] = gy; f[2] = fx; f[3] = fy
        f[4] = seconds.toFloat(); f[5] = dt.toFloat(); f[6] = sheet.toFloat(); f[7] = seed
        f[8] = vx; f[9] = vy; f[10] = scale; f[11] = roomW / roomH.toFloat()
        f[12] = 1f; f[13] = 1f; f[14] = popCount.toFloat(); f[15] = 1f
        send(0, frame, f)
    }

    private fun run(pass: String, to: Tex, vararg tex: Any) {
        GL.glBindFramebuffer(GL.GL_FRAMEBUFFER, to.fbo)
        GL.glViewport(0, 0, to.w, to.h)
        passes[pass]!!.use(*tex)
        GL.glDrawArrays(GL.GL_TRIANGLES, 0, 3)
    }

    /** One step of the burning gas. */
    private fun step(dt: Double) {
        seconds += dt
        // Kept small so the shaders' sums stay exact after days; the fire just wanders on from elsewhere.
        if (seconds > 4000) seconds -= 4000
        val d = detail
        for (k in 0 until SHEETS) {
            frame(1f / d.airW, 1f / d.airH, 1f / d.flameW, 1f / d.flameH, dt, k)
            val v = air[k]
            val f = flame[k]
            val q = push[k]
            run("push", v.b, "airTex", v.a, "flameTex", f.a); v.flip()
            run("swell", swell, "airTex", v.a, "flameTex", f.a)
            for (i in 0 until d.rounds) { run("press", q.b, "pressTex", q.a, "swellTex", swell); q.flip() }
            run("settle", v.b, "airTex", v.a, "pressTex", q.a); v.flip()
            run("burn", f.b, "airTex", v.a, "flameTex", f.a, "woodTex", wood); f.flip()
        }
    }

    /**
     * Moves the flames on by [dt] seconds of the fire's time and draws the picture into [fbo], [w] x [h].
     * [wall] is seconds on the wall, for the slow drift that keeps anything bright off one spot of the panel.
     */
    fun draw(show: FireShow, dt: Double, wall: Double, fbo: Int, w: Int, h: Int) {
        GL.glDisable(GL.GL_BLEND)
        GL.glDisable(GL.GL_SCISSOR_TEST)
        popCount = show.fill(popsOut)
        send(2, popsBuf, popsOut)
        for (i in 0 until detail.parts) step(dt / detail.parts)

        val f0 = flame[0].a
        val f1 = flame[1].a
        val f2 = flame[2].a
        frame(1f / 160, 1f / 120, 0f, 0f, dt, 0)
        run("glow", glow.b, "lastTex", glow.a, "flame0Tex", f0, "flame1Tex", f1, "flame2Tex", f2); glow.flip()
        var from = glow.a
        for (i in 1..3) {
            frame(i / 160f, 0f, 0f, 0f, dt, 0); run("blur", blur.b, "srcTex", from)
            frame(0f, i / 120f, 0f, 0f, dt, 0); run("blur", blur.a, "srcTex", blur.b)
            from = blur.a
        }
        run("light", light.b, "glowTex", glow.a, "lastTex", light.a); light.flip()
        if (listens) listen() else strength = (0.05 + 0.32 * show.pile.logs.sumOf { it.hot * (1 - 0.6 * it.age) }).toFloat()

        GL.glBindFramebuffer(GL.GL_FRAMEBUFFER, fbo)
        GL.glViewport(0, 0, w, h)
        frame(1f / detail.airW, 1f / detail.airH, 1f / detail.flameW, 1f / detail.flameH, dt, 0,
            (sin(wall / 97) * 0.011).toFloat(), (sin(wall / 131 + 1) * 0.011).toFloat(), 1.03f)
        passes["scene"]!!.use("tintTex", shown.tex[0], "litATex", shown.tex[1], "litBTex", shown.tex[2], "frontTex", shown.tex[3],
            "flame0Tex", f0, "flame1Tex", f1, "flame2Tex", f2, "glowTex", from, "lightTex", light.a)
        GL.glDrawArrays(GL.GL_TRIANGLES, 0, 3)
        if (popCount > 0) {
            GL.glEnable(GL.GL_BLEND)
            GL.glBlendFunc(GL.GL_ONE, GL.GL_ONE_MINUS_SRC_COLOR)
            passes["spark"]!!.use()
            GL.glDrawArrays(GL.GL_TRIANGLES, 0, 6 * 20 * popCount)
            GL.glDisable(GL.GL_BLEND)
        }
    }

    /** Reads how bright the fire is without making the graphics chip wait. */
    @TargetApi(24)
    private fun listen() {
        if (readSync != 0L) {
            val got = GL.glClientWaitSync(readSync, 0, 0)
            if (got != GL.GL_ALREADY_SIGNALED && got != GL.GL_CONDITION_SATISFIED) return
            GL.glDeleteSync(readSync)
            readSync = 0L
            GL.glBindBuffer(GL.GL_PIXEL_PACK_BUFFER, reader)
            val b = GL.glMapBufferRange(GL.GL_PIXEL_PACK_BUFFER, 0, 4 * 16, GL.GL_MAP_READ_BIT) as? ByteBuffer
            if (b != null) {
                val f = b.order(ByteOrder.nativeOrder()).asFloatBuffer()
                strength = ((f.get(0) + f.get(4) + f.get(8) + f.get(12)) * 0.6f + (f.get(1) + f.get(5) + f.get(9)) * 1.2f).let { if (it.isNaN()) 0f else it }
                GL.glUnmapBuffer(GL.GL_PIXEL_PACK_BUFFER)
            }
            GL.glBindBuffer(GL.GL_PIXEL_PACK_BUFFER, 0)
        }
        GL.glBindFramebuffer(GL.GL_FRAMEBUFFER, light.a.fbo)
        GL.glBindBuffer(GL.GL_PIXEL_PACK_BUFFER, reader)
        GL.glReadPixels(0, 0, 4, 1, GL.GL_RGBA, GL.GL_FLOAT, 0)
        GL.glBindBuffer(GL.GL_PIXEL_PACK_BUFFER, 0)
        readSync = GL.glFenceSync(GL.GL_SYNC_GPU_COMMANDS_COMPLETE, 0)
    }

    // The room: drawn again now and then as the logs burn, and at once wherever something moves.

    private val fine = FloatArray(4)
    private var round = 0          // which look, of LOOKS, is being drawn
    private var row = 0            // and how far down it has got
    private var fade = 0           // frames left of going over to the new picture
    private var idle = true
    private var drawnAt = -1e9     // the fire's time when the picture was last begun
    private var drawnBrand = false
    private var wasMoving = false
    /** Seconds one line of the room takes, the slowest seen lately; what a strip may cost follows from it. */
    private var lineCost = 0.0

    /** Asks for the whole room before the next frame shows. */
    private fun bakeNow() { drawnAt = -1e9; idle = true; fade = 0 }

    private fun sendPile(show: FireShow, brand: Boolean, look: Float, shrink: Float) {
        val px = 2.45f * 2f * 0.290323f / (roomW * shrink)
        val w = barkWide.toFloat()
        fine[0] = max(0f, log2(px * w / 0.96f))
        fine[1] = max(0f, log2(px * w / 3f / 0.24f))
        fine[2] = max(0f, log2(px * w / 2.4f) + 0.2f)
        fine[3] = max(0f, log2(px * w))
        show.pile.fill(pileOut, look, fine, brand)
        send(1, pileBuf, pileOut)
    }

    private fun roomPass(to: Room, look: Int, x: Int, y: Int, w: Int, h: Int, wide: Int, high: Int) {
        val jx = if (look < 0) 0f else ((look * 0.618034f + 0.5f) % 1f) - 0.5f
        val jy = if (look < 0) 0f else ((look * 0.6494f + 0.5f) % 1f) - 0.5f
        frame(jx, jy, 1f / wide, 1f / high, 0.0, 0)
        GL.glBindFramebuffer(GL.GL_FRAMEBUFFER, to.fbo)
        GL.glViewport(0, 0, wide, high)
        GL.glEnable(GL.GL_SCISSOR_TEST)
        GL.glScissor(x, y, w, h)
        if (look > 0) {
            GL.glEnable(GL.GL_BLEND)
            GL.glBlendColor(0f, 0f, 0f, 1f / (look + 1))
            GL.glBlendFunc(GL.GL_CONSTANT_ALPHA, GL.GL_ONE_MINUS_CONSTANT_ALPHA)
        }
        passes["room"]!!.use("barkTex", surfaces["barkTex"]!!, "reliefTex", surfaces["reliefTex"]!!, "endTex", surfaces["endTex"]!!,
            "brickTex", surfaces["brickTex"]!!, "brickReliefTex", surfaces["brickReliefTex"]!!, "coalTex", surfaces["coalTex"]!!)
        GL.glDrawArrays(GL.GL_TRIANGLES, 0, 3)
        GL.glDisable(GL.GL_BLEND)
        GL.glDisable(GL.GL_SCISSOR_TEST)
    }

    private fun drawWood() {
        frame(0f, 0f, 0f, 0f, 0.0, 0)
        run("wood", wood, "reliefTex", surfaces["reliefTex"]!!, "endTex", surfaces["endTex"]!!, "coalTex", surfaces["coalTex"]!!, "brickReliefTex", surfaces["brickReliefTex"]!!)
    }

    /** Draws a part of [next] over [shown], [share] of the way. The part is given in screen points. */
    private fun keep(share: Float, x: Int, y: Int, w: Int, h: Int, shrink: Float) {
        frame(shrink, shrink, 1f / roomW, 1f / roomH, 0.0, 0)
        GL.glBindFramebuffer(GL.GL_FRAMEBUFFER, shown.fbo)
        GL.glViewport(0, 0, roomW, roomH)
        GL.glEnable(GL.GL_SCISSOR_TEST)
        GL.glScissor(x, y, w, h)
        if (share < 1f) {
            GL.glEnable(GL.GL_BLEND)
            GL.glBlendColor(0f, 0f, 0f, share)
            GL.glBlendFunc(GL.GL_CONSTANT_ALPHA, GL.GL_ONE_MINUS_CONSTANT_ALPHA)
        }
        passes["keep"]!!.use("tintTex", next.tex[0], "litATex", next.tex[1], "litBTex", next.tex[2], "frontTex", next.tex[3])
        GL.glDrawArrays(GL.GL_TRIANGLES, 0, 3)
        GL.glDisable(GL.GL_BLEND)
        GL.glDisable(GL.GL_SCISSOR_TEST)
    }

    /**
     * Keeps the picture of the logs up with the logs, spending about [budget] seconds of the graphics chip's
     * time. Call before [draw].
     */
    fun tend(show: FireShow, brand: Boolean, budget: Double) {
        if (drawnAt < -1e8) {
            // The first picture: all of it, timed, so later strips can be cut to fit.
            sendPile(show, brand, detail.look, 1f)
            GL.glFinish()
            val strip = max(8, roomH / 24)
            val took = ArrayList<Double>()
            var y = 0
            while (y < roomH) {
                val t = System.nanoTime()
                roomPass(next, 0, 0, y, roomW, min(strip, roomH - y), roomW, roomH)
                GL.glFinish()
                // The first strip also pays for getting the shader ready.
                if (y > 0) took += (System.nanoTime() - t) / 1e9 / strip
                y += strip
            }
            // One strip can have had to wait for something else, so the slowest but one stands for the slowest.
            lineCost = took.sorted().dropLast(1).last()
            keep(1f, 0, 0, roomW, roomH, 1f)
            drawWood()
            drawnAt = show.time
            drawnBrand = brand
            round = 1; row = 0; idle = false; fade = 0
            return
        }
        if (show.pile.moving > 0) {
            follow(show, brand, budget)
            wasMoving = true
            rough = true
            return
        }
        if (wasMoving || brand != drawnBrand || (idle && kotlin.math.abs(show.time - drawnAt) > AGAIN)) {
            wasMoving = false
            sendPile(show, brand, detail.look, 1f)
            drawWood()
            drawnAt = show.time
            drawnBrand = brand
            round = 0; row = 0; idle = false; fade = 0
        }
        if (idle) return
        if (fade > 0) {
            keep(1f / fade, 0, 0, roomW, roomH, 1f)
            fade -= 1
            if (fade == 0) { if (rough) rough = false else idle = true }
            return
        }
        val lines = min(roomH - row, max(2, (budget / max(lineCost, 1e-7)).toInt()))
        roomPass(next, round, 0, row, roomW, lines, roomW, roomH)
        row += lines
        if (row >= roomH) {
            row = 0
            round += 1
            // What was drawn in a hurry while a log was moving gives way to the first whole look.
            if (round == 1 && rough) fade = FADE / 2
            if (round == LOOKS) fade = FADE
        }
    }

    private var rough = false
    private var lastBox = intArrayOf(0, 0, 0, 0)
    private val at = FloatArray(2)

    /** Something is flying, falling or settling: the part of the room it is in is drawn afresh every frame. */
    private fun follow(show: FireShow, brand: Boolean, budget: Double) {
        idle = false
        var x0 = 9f; var x1 = -9f; var y0 = 9f; var y1 = -9f
        fun around(x: Double, y: Double, z: Double, r: Float) {
            Pile.seen(x, y, z, at)
            val near = (2.62 / max(0.6, y + 2.62)).toFloat() * r
            x0 = min(x0, at[0] - near); x1 = max(x1, at[0] + near); y0 = min(y0, at[1] - near); y1 = max(y1, at[1] + near)
        }
        for (l in show.pile.logs) for (k in 0 until 4) around(l.p[k][0], l.p[k][1], l.p[k][2], 0.13f)
        around(-0.40, 0.0, 0.05, 0.10f)
        around(0.40, 0.0, 0.05, 0.10f)
        val box = intArrayOf(
            floor((x0 + 0.76065f) / 1.5213f * roomW).toInt().coerceIn(0, roomW - 2), floor((y0 + 0.0560f) / 0.8557f * roomH).toInt().coerceIn(0, roomH - 2),
            ceil((x1 + 0.76065f) / 1.5213f * roomW).toInt().coerceIn(2, roomW), ceil((y1 + 0.0560f) / 0.8557f * roomH).toInt().coerceIn(2, roomH),
        )
        // Where it was a moment ago has to be put right as well.
        val both = if (wasMoving) intArrayOf(min(box[0], lastBox[0]), min(box[1], lastBox[1]), max(box[2], lastBox[2]), max(box[3], lastBox[3])) else box
        lastBox = box
        val w = both[2] - both[0]
        val h = both[3] - both[1]
        val cost = lineCost * h * w / roomW
        val shrink = if (cost <= budget) 1f else max(0.30f, kotlin.math.sqrt(budget / cost).toFloat())
        sendPile(show, brand, detail.look * (if (shrink < 1f) 0.8f else 1f), shrink)
        drawWood()
        val wide = (roomW * shrink).toInt()
        val high = (roomH * shrink).toInt()
        val a = max(0, (both[0] * shrink).toInt() - 2)
        val b = max(0, (both[1] * shrink).toInt() - 2)
        roomPass(next, -1, a, b, min(wide - a, (w * shrink).toInt() + 5), min(high - b, (h * shrink).toInt() + 5), wide, high)
        keep(1f, both[0], both[1], w, h, shrink)
    }

    /** Lets go of everything on the graphics chip. */
    fun release() {
        drop(made)
        drop(simMade)
        if (roomW > 0) { drop(shown); drop(next); roomW = 0; roomH = 0 }
        for (t in surfaces.values) GL.glDeleteTextures(1, intArrayOf(t), 0)
        surfaces.clear()
        for (p in passes.values) GL.glDeleteProgram(p.id)
        passes.clear()
        GL.glDeleteBuffers(3, blocks, 0)
        GL.glDeleteBuffers(1, intArrayOf(reader), 0)
        if (readSync != 0L) GL.glDeleteSync(readSync)
        readSync = 0L
        GL.glDeleteVertexArrays(1, intArrayOf(vao), 0)
    }

    companion object {
        private const val SHEETS = 3
        /** How many slightly different looks are put together for clean edges. */
        private const val LOOKS = 6
        /** Frames over which a new picture of the room takes the old one's place. */
        private const val FADE = 12
        /** Seconds of burning before the logs are drawn again. */
        private const val AGAIN = 6.0
        private val SURFACES = arrayOf("barkTex" to "bark", "reliefTex" to "relief", "endTex" to "end", "brickTex" to "brick", "brickReliefTex" to "brickrelief", "coalTex" to "coal")
    }
}
