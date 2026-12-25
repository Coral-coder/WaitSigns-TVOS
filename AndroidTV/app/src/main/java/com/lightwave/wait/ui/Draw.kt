package com.lightwave.wait.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils

/** The sign's colours: the same palettes Park Pulse uses on Apple TV. */
object Tint {
    fun rgb(r: Double, g: Double, b: Double): Int =
        Color.rgb((r * 255 + 0.5).toInt(), (g * 255 + 0.5).toInt(), (b * 255 + 0.5).toInt())

    /** One set of the sign's colours. */
    class Look(
        val night: Int, val deep: Int, val card: Int, val line: Int, val gold: Int, val teal: Int, val rose: Int,
        val dim: Int, val glow: Int, val orange: Int, val violet: Int,
    )

    private val everyDay = Look(
        night = rgb(0.04, 0.07, 0.19), deep = rgb(0.02, 0.03, 0.10), card = rgb(0.09, 0.13, 0.30),
        line = rgb(0.18, 0.23, 0.48), gold = rgb(1.00, 0.78, 0.34), teal = rgb(0.25, 0.84, 0.78),
        rose = rgb(1.00, 0.45, 0.52), dim = rgb(0.62, 0.66, 0.86), glow = rgb(0.10, 0.08, 0.28),
        orange = rgb(1.0, 0.6, 0.3), violet = rgb(0.62, 0.52, 1.0),
    )

    /** Christmas Day: evergreen, holly red and candle gold. */
    private val christmasDay = Look(
        night = rgb(0.02, 0.10, 0.11), deep = rgb(0.01, 0.05, 0.05), card = rgb(0.03, 0.16, 0.13),
        line = rgb(0.62, 0.17, 0.18), gold = rgb(1.00, 0.83, 0.42), teal = rgb(0.42, 0.90, 0.54),
        rose = rgb(1.00, 0.42, 0.40), dim = rgb(0.76, 0.87, 0.80), glow = rgb(0.07, 0.19, 0.18),
        orange = rgb(1.0, 0.6, 0.3), violet = rgb(0.80, 0.90, 0.95),
    )

    /** Which look is on. The sign sets this from the TV's date; nothing about it is saved. */
    var christmas = false
    private val look: Look get() = if (christmas) christmasDay else everyDay

    val night: Int get() = look.night
    val deep: Int get() = look.deep
    val card: Int get() = look.card
    val line: Int get() = look.line
    val gold: Int get() = look.gold
    val teal: Int get() = look.teal
    val rose: Int get() = look.rose
    val dim: Int get() = look.dim
    val glow: Int get() = look.glow
    val orange: Int get() = look.orange
    val violet: Int get() = look.violet
    const val white = Color.WHITE

    /** Colour for a wait: short is calm, long is hot. */
    fun wait(minutes: Int): Int = when {
        minutes < 20 -> teal
        minutes < 45 -> gold
        minutes < 75 -> orange
        else -> rose
    }

    /** The same colour at another opacity (0...1). */
    fun a(color: Int, alpha: Double): Int =
        (color and 0x00FFFFFF) or (((alpha.coerceIn(0.0, 1.0) * 255 + 0.5).toInt()) shl 24)
}

object Face {
    val regular: Typeface = Typeface.create("sans-serif", Typeface.NORMAL)
    val medium: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    val bold: Typeface = Typeface.create("sans-serif", Typeface.BOLD)
    val heavy: Typeface = Typeface.create("sans-serif-black", Typeface.NORMAL)
}

/** Text drawing for the sign: single lines that shrink to fit, and short wrapped blocks. */
class Ink {
    val paint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val fm = Paint.FontMetrics()

    private fun use(size: Float, face: Typeface, color: Int) {
        paint.textSize = size
        paint.typeface = face
        paint.color = color
    }

    /** Height of one line of this text. */
    fun height(size: Float, face: Typeface): Float {
        use(size, face, 0)
        paint.getFontMetrics(fm)
        return fm.descent - fm.ascent
    }

    /** How far the baseline sits below the top of a line. */
    fun rise(size: Float, face: Typeface): Float {
        use(size, face, 0)
        paint.getFontMetrics(fm)
        return -fm.ascent
    }

    fun width(s: String, size: Float, face: Typeface): Float {
        use(size, face, 0)
        return paint.measureText(s)
    }

    /**
     * One line with its baseline at [baseline]. [align] is -1 (x is the left edge), 0 (x is the
     * middle) or 1 (x is the right edge). Text too wide for [maxWidth] shrinks down to [minScale]
     * of its size, then is cut with an ellipsis. Returns the width drawn.
     */
    fun at(
        c: Canvas, s: String, x: Float, baseline: Float, size: Float, face: Typeface, color: Int,
        align: Int = -1, maxWidth: Float = 100_000f, minScale: Float = 1f,
    ): Float {
        if (s.isEmpty()) return 0f
        use(size, face, color)
        var text = s
        var w = paint.measureText(text)
        if (w > maxWidth) {
            val scale = maxOf(minScale, maxWidth / w)
            paint.textSize = size * scale
            w = paint.measureText(text)
            if (w > maxWidth + 0.5f) {
                text = TextUtils.ellipsize(text, paint, maxWidth, TextUtils.TruncateAt.END).toString()
                w = paint.measureText(text)
            }
        }
        val left = when (align) {
            0 -> x - w / 2
            1 -> x - w
            else -> x
        }
        c.drawText(text, left, baseline, paint)
        return w
    }

    /** One line inside a row whose top is [top]; the row is as tall as [height] says. Returns that height. */
    fun line(
        c: Canvas, s: String, x: Float, top: Float, size: Float, face: Typeface, color: Int,
        align: Int = -1, maxWidth: Float = 100_000f, minScale: Float = 1f,
    ): Float {
        val h = height(size, face)
        at(c, s, x, top + rise(size, face), size, face, color, align, maxWidth, minScale)
        return h
    }

    class Laid(val lines: List<String>, val size: Float, val lineHeight: Float) {
        val height: Float get() = lines.size * lineHeight
    }

    /** Breaks text into at most [maxLines] lines, shrinking down to [minScale] before cutting it. */
    fun lay(s: String, size: Float, face: Typeface, maxWidth: Float, maxLines: Int, minScale: Float = 1f): Laid {
        var scale = 1f
        while (true) {
            use(size * scale, face, 0)
            val lines = wrap(s, maxWidth, maxLines, force = false)
            if (lines != null) return Laid(lines, size * scale, height(size * scale, face))
            if (scale <= minScale + 0.001f) break
            scale = maxOf(minScale, scale - 0.05f)
        }
        use(size * minScale, face, 0)
        val forced = wrap(s, maxWidth, maxLines, force = true) ?: listOf(s)
        return Laid(forced, size * minScale, height(size * minScale, face))
    }

    fun draw(c: Canvas, laid: Laid, x: Float, top: Float, face: Typeface, color: Int, align: Int = -1) {
        val rise = rise(laid.size, face)
        use(laid.size, face, color)
        var y = top
        for (line in laid.lines) {
            val w = paint.measureText(line)
            val left = when (align) {
                0 -> x - w / 2
                1 -> x - w
                else -> x
            }
            c.drawText(line, left, y + rise, paint)
            y += laid.lineHeight
        }
    }

    /** Greedy word wrap with the paint as it stands. Null when the text needs more room (unless forced). */
    private fun wrap(s: String, maxWidth: Float, maxLines: Int, force: Boolean): List<String>? {
        val words = s.trim().split(' ').filter { it.isNotEmpty() }
        if (words.isEmpty()) return listOf("")
        val lines = ArrayList<String>()
        var current = ""
        var i = 0
        while (i < words.size) {
            val word = words[i]
            val candidate = if (current.isEmpty()) word else "$current $word"
            if (paint.measureText(candidate) <= maxWidth) {
                current = candidate
                i++
                continue
            }
            if (current.isEmpty()) {
                // One word wider than the whole line.
                if (!force) return null
                current = word
                i++
            }
            if (lines.size == maxLines - 1) {
                if (!force) return null
                val rest = (listOf(current) + words.subList(i, words.size)).joinToString(" ")
                lines.add(TextUtils.ellipsize(rest, paint, maxWidth, TextUtils.TruncateAt.END).toString())
                return lines
            }
            lines.add(current)
            current = ""
        }
        if (current.isNotEmpty()) {
            if (paint.measureText(current) > maxWidth) {
                if (!force) return null
                current = TextUtils.ellipsize(current, paint, maxWidth, TextUtils.TruncateAt.END).toString()
            }
            lines.add(current)
        }
        return lines
    }
}
