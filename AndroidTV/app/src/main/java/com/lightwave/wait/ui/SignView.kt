package com.lightwave.wait.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.PorterDuffXfermode
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.SystemClock
import android.view.KeyEvent
import android.view.View
import android.widget.FrameLayout
import com.lightwave.wait.core.AppModel
import com.lightwave.wait.core.Christmas
import com.lightwave.wait.core.ClockText
import com.lightwave.wait.core.MapMath
import com.lightwave.wait.core.ParkBoard
import com.lightwave.wait.core.RideStatus
import com.lightwave.wait.core.RideWait
import com.lightwave.wait.core.Route
import com.lightwave.wait.core.SeededRandom
import com.lightwave.wait.core.SignLogic
import com.lightwave.wait.core.SignSlide
import java.io.File
import java.util.TimeZone
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

/**
 * The rotating sign, drawn by hand on a canvas so it looks the same on every TV. Everything is
 * laid out for a 1920 x 1080 screen and scaled to whatever the TV really has.
 */
class SignView(context: Context, private val model: AppModel, tileDir: File, userAgent: String) :
    View(context), RouteView {

    /** The sign, the yule log over it, and over that the mark that says the sign is held. */
    private val stage = object : FrameLayout(context) {
        override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean =
            this@SignView.onKeyDown(keyCode, event) || super.onKeyDown(keyCode, event)
    }
    override val view: View get() = stage

    private val ink = Ink()
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val bitmapPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val softPaint = Paint(Paint.FILTER_BITMAP_FLAG).apply { alpha = 128 }
    private val tilePaint = Paint(Paint.FILTER_BITMAP_FLAG).apply {
        // The map is toned down to sit in the night sky and let the wait pins stand out.
        val m = ColorMatrix()
        m.setSaturation(0.45f)
        val dark = ColorMatrix()
        dark.setScale(0.55f, 0.58f, 0.72f, 1f)
        m.postConcat(dark)
        colorFilter = ColorMatrixColorFilter(m)
    }
    private val sparkPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.ADD) }
    private val path = Path()
    private val rect = RectF()

    private val photos = Photos({ model.media.photoFile(it) }) { invalidate() }
    private val tiles = MapTiles(tileDir, userAgent) { invalidate() }

    // Design units: the screen is treated as W x H with one unit = u pixels.
    private var u = 1f
    private var W = 1920f
    private var H = 1080f
    private var backdrop: Bitmap? = null

    private var slides: List<SignSlide> = emptyList()
    private var index = 0
    private var currentId: String? = null
    private var shownAt = 0L
    private var paused = false
    private var photoCursor = 0
    private var lastSeconds = 0.0
    private var fadeFrom: SignSlide? = null
    private var fadeStart = 0L
    private var lastBuild = 0L
    private var ticker = ""
    private var tickerWidth = 0f
    private var running = false
    private val started = SystemClock.uptimeMillis()

    // December only.
    private var christmas = false
    /** Every park on the sign has closed: the yule log stays up instead of taking turns. */
    private var parksClosed = false
    private var garland: Bitmap? = null
    private val hearth = HearthView(context, model.yule, fresh = false)
    private val heldMark = object : View(context) {
        override fun onDraw(canvas: Canvas) {
            canvas.scale(u, u)
            held(canvas)
        }
    }

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        val all = FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT)
        stage.addView(this, all)
        stage.addView(hearth, FrameLayout.LayoutParams(all))
        heldMark.visibility = View.GONE
        stage.addView(heldMark, FrameLayout.LayoutParams(all))
        // A tap (on a TV with a touch screen or a mouse) opens the menu, like Back on the remote.
        setOnClickListener { model.route = Route.Menu }
    }

    // RouteView

    override fun refresh() {
        lastBuild = 0
        hearth.refresh()
        invalidate()
    }

    override fun onShown() {
        running = true
        shownAt = SystemClock.uptimeMillis()
        lastBuild = 0
        invalidate()
    }

    override fun onHidden() {
        running = false
        hearth.burn(false)
    }

    override fun onResume() {
        running = true
        invalidate()
    }

    override fun onPause() {
        running = false
        hearth.burn(false)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w <= 0 || h <= 0) return
        u = minOf(w / 1920f, h / 1080f)
        W = w / u
        H = h / u
        backdrop = null
    }

    // Remote

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val now = SystemClock.uptimeMillis()
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_MEDIA_NEXT, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> step(1, now)
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_MEDIA_PREVIOUS, KeyEvent.KEYCODE_MEDIA_REWIND -> step(-1, now)
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PAUSE,
            KeyEvent.KEYCODE_SPACE -> {
                if (event.repeatCount == 0) {
                    paused = !paused
                    shownAt = now
                }
            }
            KeyEvent.KEYCODE_DPAD_UP -> {
                if (slides.getOrNull(index) != SignSlide.YuleLog) model.route = Route.Menu
                else if (event.repeatCount == 0) hearth.toss(tossPower())
            }
            KeyEvent.KEYCODE_MENU, KeyEvent.KEYCODE_DPAD_DOWN -> model.route = Route.Menu
            else -> return super.onKeyDown(keyCode, event)
        }
        invalidate()
        return true
    }

    // Which slide

    private fun rebuild(nowUp: Long, now: Long) {
        lastBuild = nowUp
        dress(Christmas.lookIsOn(now))
        val s = model.settings
        val boards = model.parks.boards
        val logIsOn = Christmas.logIsOn(now)
        parksClosed = logIsOn && Christmas.allParksClosed(boards, now)
        val list = SignLogic.buildSlides(s, boards, model.parks.places, model.media.photos, photoCursor, now, logIsOn)
        var i = currentId?.let { id -> list.indexOfFirst { it.id == id } } ?: -1
        if (i < 0) {
            // The slide on screen is gone (or this is the first build): show what took its place.
            i = index.coerceIn(0, maxOf(0, list.size - 1))
            fadeFrom = null
            shownAt = nowUp
        }
        slides = list
        index = i
        currentId = list.getOrNull(i)?.id
        if (s.secondsPerScreen != lastSeconds) {
            lastSeconds = s.secondsPerScreen
            shownAt = nowUp
        }
        val line = if (s.ticker) SignLogic.tickerLine(boards, s.use24Hour, now) else ""
        if (line != ticker) {
            ticker = line
            tickerWidth = ink.width(line, 28f, Face.medium)
        }
        photos.forget(model.media.photos.toSet())
    }

    /** Puts the Christmas look on, or takes it off again. Her own settings are never touched. */
    private fun dress(on: Boolean) {
        Tint.christmas = on
        if (on == christmas) return
        christmas = on
        backdrop = null
        garland = if (on) ChristmasArt.load(context.assets, "garland.png") else null
    }

    private fun show(i: Int, nowUp: Long) {
        val old = slides.getOrNull(index)
        val next = slides.getOrNull(i)
        if (old != null && next != null && old.id != next.id) {
            fadeFrom = old
            fadeStart = nowUp
        }
        index = i
        currentId = next?.id
        shownAt = nowUp
    }

    private fun step(delta: Int, nowUp: Long) {
        if (slides.isEmpty()) return
        var i = index + delta
        if (i >= slides.size) {
            // Each time round, the photo screen moves on to the next photo.
            photoCursor += 1
            val old = slides.getOrNull(index)
            rebuild(nowUp, System.currentTimeMillis())
            if (slides.isEmpty()) return
            if (old != null && slides[0].id != old.id) {
                fadeFrom = old
                fadeStart = nowUp
            }
            index = 0
            currentId = slides[0].id
            shownAt = nowUp
            return
        }
        if (i < 0) i = slides.size - 1
        show(i, nowUp)
    }

    private fun advance(nowUp: Long) {
        val asked = model.takeJump()
        if (asked != null) {
            val i = slides.indexOfFirst { it.screen == asked }
            if (i >= 0) show(i, nowUp)
        }
        // One screen alone still steps: that is what moves a photos-only sign on to its next photo.
        if (!paused && slides.isNotEmpty() && nowUp - shownAt >= (model.settings.secondsPerScreen * 1000).toLong()) {
            // Once the parks have closed the sign goes to the yule log and stays there. The remote and the
            // phone can still bring up another screen, which has its turn before the log is back.
            val log = if (parksClosed) slides.indexOf(SignSlide.YuleLog) else -1
            if (log < 0) step(1, nowUp) else if (log != index) show(log, nowUp)
        }
        if (index >= slides.size) index = maxOf(0, slides.size - 1)
    }

    // Drawing

    override fun onDraw(canvas: Canvas) {
        val nowUp = SystemClock.uptimeMillis()
        val now = System.currentTimeMillis()
        if (nowUp - lastBuild >= 1000) rebuild(nowUp, now)
        advance(nowUp)
        val s = model.settings
        val t = (nowUp - started) / 1000.0

        drawBackdrop(canvas)
        canvas.save()
        canvas.scale(u, u)
        if (christmas) snow(canvas, t)

        val top = if (s.streamers) 56f else 0f
        val bottom = H - (if (s.ticker) 48f else 0f)
        val current = slides.getOrNull(index)
        val from = fadeFrom
        val p = if (from != null) ((nowUp - fadeStart) / 800f).coerceIn(0f, 1f) else 1f
        var fading = false
        if (current == null) {
            note(canvas, "Pick some screens from your phone", W / 2, top + (bottom - top) / 2 - 22f, W - 200f)
        } else if (from != null && p < 1f) {
            fading = true
            var n = canvas.saveLayerAlpha(0f, 0f, W, H, ((1f - p) * 255).toInt())
            slide(canvas, from, top, bottom, now, t)
            canvas.restoreToCount(n)
            n = canvas.saveLayerAlpha(0f, 0f, W, H, (p * 255).toInt())
            slide(canvas, current, top, bottom, now, t)
            canvas.restoreToCount(n)
        } else {
            fadeFrom = null
            slide(canvas, current, top, bottom, now, t)
        }

        if (s.streamers && !(christmas && garland(canvas, t))) streamers(canvas, t)
        val tickerOn = s.ticker && ticker.isNotEmpty()
        if (tickerOn) tickerBar(canvas, t)
        val logOn = yuleLog(current, if (fading) from else null, p)
        val mark = if (paused && logOn) View.VISIBLE else View.GONE
        if (heldMark.visibility != mark) heldMark.post { heldMark.visibility = mark }
        if (paused) held(canvas)
        canvas.restore()

        if (running) {
            // The log moves by itself; the sign under it only has to watch the clock.
            if (logOn && !fading) postInvalidateDelayed(250)
            else if (s.streamers || tickerOn || fading || current is SignSlide.Countdown || christmas) postInvalidateOnAnimation()
            else postInvalidateDelayed(500)
        }
    }

    /**
     * The yule log fills the whole screen, over the garland and the moving line, and fades in and out
     * with its turn. True while any of it shows.
     */
    private fun yuleLog(current: SignSlide?, from: SignSlide?, p: Float): Boolean {
        val show = when {
            current == SignSlide.YuleLog -> if (from == null || from == SignSlide.YuleLog) 1f else p
            from == SignSlide.YuleLog -> 1f - p
            else -> 0f
        }
        // Lit one screen early, so it is already burning when its turn comes.
        val next = if (slides.isEmpty()) null else slides[(index + 1) % slides.size]
        val lit = running && (show > 0f || next == SignSlide.YuleLog || parksClosed)
        // Not from inside the drawing: this adds and takes away views.
        post {
            hearth.burn(lit && running)
            hearth.show(show)
        }
        return show > 0f
    }

    private fun drawBackdrop(canvas: Canvas) {
        var b = backdrop
        if (b == null || b.width != width || b.height != height) {
            b = Bitmap.createBitmap(maxOf(1, width), maxOf(1, height), Bitmap.Config.ARGB_8888)
            val c = Canvas(b)
            val sky = Paint()
            sky.shader = LinearGradient(
                0f, 0f, 0f, height.toFloat(),
                intArrayOf(Tint.deep, Tint.night, Tint.glow), null, Shader.TileMode.CLAMP,
            )
            c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), sky)
            val night = if (christmas) ChristmasArt.load(context.assets, "night.jpg") else null
            if (night != null) {
                val cover = maxOf(width / night.width.toFloat(), height / night.height.toFloat())
                val w = night.width * cover
                val h = night.height * cover
                rect.set((width - w) / 2, height - h, (width + w) / 2, height.toFloat())
                c.drawBitmap(night, null, rect, bitmapPaint)
                night.recycle()
                backdrop = b
                canvas.drawBitmap(b, 0f, 0f, null)
                return
            }
            val rng = SeededRandom(7)
            val star = Paint(Paint.ANTI_ALIAS_FLAG)
            for (i in 0 until 220) {
                val x = rng.next() * width
                val y = rng.next() * height * 0.85
                val d = (0.6 + rng.next() * 1.8) * u
                star.color = Tint.a(Tint.white, 0.25 + rng.next() * 0.6)
                c.drawCircle(x.toFloat(), y.toFloat(), (d / 2).toFloat(), star)
            }
            backdrop = b
        }
        canvas.drawBitmap(b, 0f, 0f, null)
    }

    private fun slide(c: Canvas, slide: SignSlide, top: Float, bottom: Float, now: Long, t: Double) {
        val s = model.settings
        val boards = model.parks.boards
        when (slide) {
            SignSlide.Welcome -> welcome(c, top, bottom, now)
            is SignSlide.Waits -> {
                val board = boards.firstOrNull { it.id == slide.parkId } ?: return
                val hours = board.mainHours?.let { ClockText.span(it, board.timeZone, s.use24Hour) } ?: ""
                val pageText = if (slide.pages > 1) "${slide.page + 1} of ${slide.pages}" else ""
                tilesSlide(
                    c, top, bottom, board.name,
                    listOf(hours, pageText).filter { it.isNotEmpty() }.joinToString("   "),
                    SignLogic.pageOf(SignLogic.rides(board, s), slide.page),
                    board.error ?: "No ride times reported right now",
                    ClockText.ago(board.liveUpdated, now),
                )
            }
            is SignSlide.Greetings -> {
                val board = boards.firstOrNull { it.id == slide.parkId } ?: return
                val pageText = if (slide.pages > 1) "   ${slide.page + 1} of ${slide.pages}" else ""
                tilesSlide(
                    c, top, bottom, "Meet characters", board.name + pageText,
                    SignLogic.pageOf(SignLogic.greetings(board), slide.page),
                    board.error ?: "No character times reported right now",
                    ClockText.ago(board.liveUpdated, now),
                )
            }
            is SignSlide.ParkMap -> {
                val board = boards.firstOrNull { it.id == slide.parkId } ?: return
                map(c, top, bottom, board)
            }
            SignSlide.Hours -> hours(c, top, bottom, boards, now)
            SignSlide.Countdown -> countdown(c, top, bottom, now, t)
            is SignSlide.Photo -> photo(c, top, bottom, slide.name)
            // Drawn last, over everything, by yuleLog().
            SignSlide.YuleLog -> {}
        }
    }

    private fun note(c: Canvas, text: String, cx: Float, top: Float, maxWidth: Float) {
        val laid = ink.lay(text, 36f, Face.medium, maxWidth, 3, 0.7f)
        ink.draw(c, laid, cx, top, Face.medium, Tint.dim, 0)
    }

    /** Title on the left, a quieter line on the right, on one baseline. Returns the header's height. */
    private fun header(c: Canvas, title: String, subtitle: String, x: Float, top: Float, width: Float): Float {
        val h = ink.height(64f, Face.heavy)
        val baseline = top + ink.rise(64f, Face.heavy)
        val subWidth = if (subtitle.isEmpty()) 0f else
            ink.at(c, subtitle, x + width, baseline, 30f, Face.medium, Tint.dim, 1, width * 0.55f, 0.7f)
        ink.at(c, title, x, baseline, 64f, Face.heavy, Tint.gold, -1, width - subWidth - 40f, 0.5f)
        return h
    }

    private fun welcome(c: Canvas, top: Float, bottom: Float, now: Long) {
        val s = model.settings
        val name = s.guestName.trim()
        val hello = ink.lay(if (name.isEmpty()) "Welcome" else "Welcome, $name", 96f, Face.heavy, W - 160f, 2, 0.5f)
        val zone = TimeZone.getDefault()
        val clockH = ink.height(170f, Face.bold)
        val dateH = ink.height(40f, Face.medium)
        val opening = SignLogic.nextOpening(model.parks.boards, now, s.use24Hour)
        val openH = if (opening != null) 10f + ink.height(34f, Face.medium) else 0f
        val total = hello.height + 28f + clockH + 28f + dateH + (if (opening != null) 28f + openH else 0f)
        var y = top + (bottom - top - total) / 2
        ink.draw(c, hello, W / 2, y, Face.heavy, Tint.gold, 0)
        y += hello.height + 28f
        ink.line(c, ClockText.time(now, zone, s.use24Hour), W / 2, y, 170f, Face.bold, Tint.white, 0)
        y += clockH + 28f
        ink.line(c, ClockText.longDate(now, zone), W / 2, y, 40f, Face.medium, Tint.dim, 0)
        y += dateH + 28f
        if (opening != null) ink.line(c, opening, W / 2, y + 10f, 34f, Face.medium, Tint.teal, 0, W - 160f, 0.6f)
    }

    private fun tilesSlide(
        c: Canvas, top: Float, bottom: Float, title: String, subtitle: String,
        list: List<RideWait>, emptyText: String, updated: String?,
    ) {
        val pad = 70f
        var y = top + pad
        y += header(c, title, subtitle, pad, y, W - 2 * pad) + 30f
        if (list.isEmpty()) {
            note(c, emptyText, W / 2, y + 120f, W - 2 * pad)
        } else {
            val gap = 26f
            val tw = (W - 2 * pad - 2 * gap) / 3
            val th = 146f
            for ((n, ride) in list.withIndex()) {
                tile(c, ride, pad + (n % 3) * (tw + gap), y + (n / 3) * (th + gap), tw, th)
            }
        }
        if (updated != null) {
            ink.line(c, updated, pad, bottom - pad - ink.height(22f, Face.regular), 22f, Face.regular, Tint.dim)
        }
    }

    private fun tile(c: Canvas, ride: RideWait, x: Float, y: Float, w: Float, h: Float) {
        rect.set(x, y, x + w, y + h)
        fill.color = Tint.a(Tint.card, 0.85)
        c.drawRoundRect(rect, 26f, 26f, fill)
        stroke.color = Tint.line
        stroke.strokeWidth = 2f
        c.drawRoundRect(rect, 26f, 26f, stroke)

        val bx = x + 18f
        val by = y + 18f
        rect.set(bx, by, bx + 150f, by + 110f)
        val wait = ride.wait
        val open = ride.status == RideStatus.OPERATING
        if (open && wait != null) {
            fill.color = Tint.wait(wait)
            c.drawRoundRect(rect, 20f, 20f, fill)
            ink.at(c, wait.toString(), bx + 75f, by + 68f, 64f, Face.heavy, Tint.deep, 0, 134f, 0.6f)
            ink.at(c, "min", bx + 75f, by + 96f, 22f, Face.medium, Tint.deep, 0)
        } else {
            stroke.color = Tint.line
            stroke.strokeWidth = 3f
            c.drawRoundRect(rect, 20f, 20f, stroke)
            val h30 = ink.height(30f, Face.bold)
            ink.line(
                c, if (open) "Open" else ride.status.label, bx + 75f, by + (110f - h30) / 2, 30f, Face.bold,
                if (open) Tint.teal else Tint.dim, 0, 134f, 0.6f,
            )
        }

        val tx = bx + 150f + 20f
        val textWidth = x + w - 18f - tx
        val name = ink.lay(ride.name, 30f, Face.medium, textWidth, 2, 0.7f)
        val second = ride.note ?: (if (open) ride.singleRider?.let { "Single rider $it min" } else null)
        val secondH = if (second != null) 6f + ink.height(22f, Face.regular) else 0f
        var ty = y + (h - name.height - secondH) / 2
        ink.draw(c, name, tx, ty, Face.medium, Tint.white)
        ty += name.height + 6f
        if (second != null) ink.line(c, second, tx, ty, 22f, Face.regular, Tint.dim, -1, textWidth)
    }

    private fun hours(c: Canvas, top: Float, bottom: Float, boards: List<ParkBoard>, now: Long) {
        val s = model.settings
        val pad = 70f
        var y = top + pad
        y += header(c, "Today in the parks", ClockText.shortDate(now, TimeZone.getDefault()), pad, y, W - 2 * pad) + 30f
        val gap = 30f
        val cw = (W - 2 * pad - gap) / 2
        val inner = cw - 48f
        val nameH = ink.height(36f, Face.bold)
        val rowH = ink.height(26f, Face.medium)

        class Card(val board: ParkBoard, val shows: Ink.Laid?, val height: Float)
        val cards = boards.map { b ->
            val rows = maxOf(1, b.hoursToday.size)
            val next = b.showsToday.filter { it.start > now }.sortedBy { it.start }.take(3)
            val shows = if (next.isEmpty()) null else ink.lay(
                next.joinToString(" · ") { "${it.name} ${ClockText.time(it.start, b.timeZone, s.use24Hour)}" },
                22f, Face.regular, inner, 2,
            )
            Card(b, shows, 24f + nameH + rows * (10f + rowH) + (if (shows != null) 10f + shows.height else 0f) + 24f)
        }
        var n = 0
        while (n < cards.size) {
            val row = cards.subList(n, minOf(n + 2, cards.size))
            val rowHeight = row.maxOf { it.height }
            if (y + rowHeight > bottom - 20f) break
            for ((col, card) in row.withIndex()) {
                val x = pad + col * (cw + gap)
                rect.set(x, y, x + cw, y + rowHeight)
                fill.color = Tint.a(Tint.card, 0.85)
                c.drawRoundRect(rect, 26f, 26f, fill)
                val b = card.board
                var cy = y + 24f
                ink.line(c, b.name, x + 24f, cy, 36f, Face.bold, Tint.gold, -1, inner, 0.6f)
                cy += nameH + 10f
                if (b.hoursToday.isEmpty()) {
                    ink.line(c, b.error ?: "No hours listed today", x + 24f, cy, 26f, Face.regular, Tint.dim, -1, inner, 0.7f)
                    cy += rowH + 10f
                } else {
                    for (entry in b.hoursToday) {
                        val span = ClockText.span(entry, b.timeZone, s.use24Hour)
                        val spanW = ink.at(c, span, x + cw - 24f, cy + ink.rise(26f, Face.medium), 26f, Face.medium, Tint.white, 1)
                        ink.line(c, entry.label, x + 24f, cy, 26f, Face.medium, Tint.dim, -1, inner - spanW - 20f, 0.7f)
                        cy += rowH + 10f
                    }
                }
                card.shows?.let { ink.draw(c, it, x + 24f, cy, Face.regular, Tint.teal) }
            }
            y += rowHeight + gap
            n += 2
        }
    }

    private fun countdown(c: Canvas, top: Float, bottom: Float, now: Long, t: Double) {
        fireworks(c, top, bottom, t)
        val s = model.settings
        val target = s.countdownDate ?: return
        val parts = SignLogic.countdownParts(target, now)
        val title = if (s.countdownTitle.isEmpty()) "Countdown" else s.countdownTitle
        val titleH = ink.height(80f, Face.heavy)
        val done = parts.all { it == 0 }
        val bodyH = if (done) ink.height(120f, Face.heavy) else ink.height(150f, Face.heavy) + 4f + ink.height(32f, Face.medium)
        var y = top + (bottom - top - titleH - 30f - bodyH) / 2
        ink.line(c, title, W / 2, y, 80f, Face.heavy, Tint.gold, 0, W - 200f, 0.5f)
        y += titleH + 30f
        if (done) {
            ink.line(c, "Today's the day!", W / 2, y, 120f, Face.heavy, Tint.white, 0, W - 200f, 0.5f)
            return
        }
        val labels = arrayOf("days", "hours", "min", "sec")
        val unitW = 260f
        val total = 4 * unitW + 3 * 40f
        var x = (W - total) / 2 + unitW / 2
        val numH = ink.height(150f, Face.heavy)
        for (i in 0 until 4) {
            ink.line(c, parts[i].toString(), x, y, 150f, Face.heavy, Tint.white, 0, unitW + 30f, 0.5f)
            ink.line(c, labels[i], x, y + numH + 4f, 32f, Face.medium, Tint.teal, 0)
            x += unitW + 40f
        }
    }

    private val burstColors: IntArray
        get() = intArrayOf(Tint.gold, Tint.teal, Tint.rose, Tint.white, Tint.rgb(0.6, 0.5, 1.0), Tint.rgb(0.4, 1.0, 0.5))

    /** Bursts that rise, open and fade, on a loop. */
    private fun fireworks(c: Canvas, top: Float, bottom: Float, t: Double) {
        val w = W.toDouble()
        val h = (bottom - top).toDouble()
        val burstColors = burstColors
        for (slot in 0 until 6) {
            val period = 3.2 + slot * 0.37
            val shifted = t + slot * 1.1
            val cycle = floor(shifted / period)
            val local = shifted - cycle * period
            val rng = SeededRandom(abs(cycle.toLong()) * 31 + slot * 977L)
            val cx = w * (0.12 + rng.next() * 0.76)
            val cy = h * (0.12 + rng.next() * 0.38)
            val color = burstColors[(rng.next() * burstColors.size).toInt() % burstColors.size]
            val rise = 0.8
            if (local < rise) {
                val y = h - (h - cy) * (local / rise)
                sparkPaint.color = Tint.a(color, 0.9)
                c.drawCircle(cx.toFloat(), top + y.toFloat(), 3f, sparkPaint)
                continue
            }
            val age = local - rise
            val life = 2.0
            if (age >= life) continue
            val fade = 1 - age / life
            val radius = 40 + age * 210 * (1 - age / (life * 2.2))
            val sparks = 28 + (rng.next() * 18).toInt()
            sparkPaint.color = Tint.a(color, fade)
            val r = (2.5 + 3 * fade).toFloat()
            for (i in 0 until sparks) {
                val a = i.toDouble() / sparks * PI * 2 + rng.next() * 0.2
                val x = cx + cos(a) * radius
                val y = cy + sin(a) * radius + age * age * 40
                c.drawCircle(x.toFloat(), top + y.toFloat(), r, sparkPaint)
            }
        }
    }

    private fun photo(c: Canvas, top: Float, bottom: Float, name: String) {
        val shot = photos.get(name, maxOf(1, width), maxOf(1, height)) ?: return
        c.save()
        c.clipRect(0f, top, W, bottom)
        val areaW = W
        val areaH = bottom - top
        // The same picture, soft and stretched to cover, fills what the photo's shape leaves empty.
        val sw = shot.soft.width.toFloat()
        val sh = shot.soft.height.toFloat()
        val cover = maxOf(areaW / sw, areaH / sh)
        rect.set((areaW - sw * cover) / 2, top + (areaH - sh * cover) / 2, (areaW + sw * cover) / 2, top + (areaH + sh * cover) / 2)
        c.drawBitmap(shot.soft, null, rect, softPaint)
        val fw = shot.full.width.toFloat()
        val fh = shot.full.height.toFloat()
        val fit = minOf(areaW / fw, areaH / fh)
        rect.set((areaW - fw * fit) / 2, top + (areaH - fh * fit) / 2, (areaW + fw * fit) / 2, top + (areaH + fh * fit) / 2)
        c.drawBitmap(shot.full, null, rect, bitmapPaint)
        c.restore()
    }

    private fun map(c: Canvas, top: Float, bottom: Float, board: ParkBoard) {
        val pad = 70f
        var y = top + 70f
        y += header(c, board.name, "Live waits on the map", pad, y, W - 2 * pad) + 24f
        val mx = pad
        val mw = W - 2 * pad
        val mh = bottom - 90f - y
        if (mh < 100f) return
        val places = model.parks.places
        val placed = board.rides.filter { places.containsKey(it.id) }
        val box = MapMath.bounds(placed.mapNotNull { places[it.id] }) ?: return
        // Tiles are fetched for the TV's real pixels, then drawn in sign units.
        val fit = MapMath.fit(box, (mw * u).toDouble(), (mh * u).toDouble())

        rect.set(mx, y, mx + mw, y + mh)
        path.reset()
        path.addRoundRect(rect, 30f, 30f, Path.Direction.CW)
        fill.color = Tint.card
        c.drawPath(path, fill)
        c.save()
        c.clipPath(path)
        for (spot in MapMath.tiles(fit, (mw * u).toDouble(), (mh * u).toDouble())) {
            val bitmap = tiles.get(spot.zoom, spot.x, spot.y) ?: continue
            val l = mx + (spot.left / u).toFloat()
            val tp = y + (spot.top / u).toFloat()
            val size = (spot.size / u).toFloat()
            rect.set(l, tp, l + size + 0.5f, tp + size + 0.5f)
            c.drawBitmap(bitmap, null, rect, tilePaint)
        }

        // Closed rides as quiet dots first, then the waits, longest on top.
        for (ride in placed) {
            if (ride.status == RideStatus.OPERATING && ride.wait != null) continue
            val p = places[ride.id] ?: continue
            val px = mx + (fit.screenX(p.longitude) / u).toFloat()
            val py = y + (fit.screenY(p.latitude) / u).toFloat()
            fill.color = Tint.a(Tint.dim, 0.7)
            c.drawCircle(px, py, 7f, fill)
            stroke.color = Tint.a(Tint.white, 0.6)
            stroke.strokeWidth = 1.5f
            c.drawCircle(px, py, 7f, stroke)
        }
        for (ride in placed.filter { it.status == RideStatus.OPERATING && it.wait != null }.sortedBy { it.wait ?: 0 }) {
            val wait = ride.wait ?: continue
            val p = places[ride.id] ?: continue
            val px = mx + (fit.screenX(p.longitude) / u).toFloat()
            val py = y + (fit.screenY(p.latitude) / u).toFloat()
            val label = wait.toString()
            val pw = maxOf(46f, ink.width(label, 22f, Face.heavy) + 20f)
            rect.set(px - pw / 2, py - 18f, px + pw / 2, py + 18f)
            fill.color = Tint.wait(wait)
            c.drawRoundRect(rect, 18f, 18f, fill)
            stroke.color = Tint.a(Tint.white, 0.8)
            stroke.strokeWidth = 2f
            c.drawRoundRect(rect, 18f, 18f, stroke)
            ink.at(c, label, px, py + 8f, 22f, Face.heavy, Tint.deep, 0)
        }

        // The map pictures are OpenStreetMap's; they ask for this credit on the map.
        val credit = "© OpenStreetMap contributors"
        val creditW = ink.width(credit, 16f, Face.regular)
        rect.set(mx + mw - creditW - 34f, y + mh - 40f, mx + mw - 14f, y + mh - 12f)
        fill.color = Tint.a(Tint.deep, 0.7)
        c.drawRoundRect(rect, 14f, 14f, fill)
        ink.at(c, credit, mx + mw - 24f, y + mh - 20f, 16f, Face.regular, Tint.a(Tint.white, 0.85), 1)
        c.restore()

        rect.set(mx, y, mx + mw, y + mh)
        stroke.color = Tint.line
        stroke.strokeWidth = 3f
        c.drawRoundRect(rect, 30f, 30f, stroke)
    }


    /** Two rows of party streamers along the top, swaying a little. */
    private fun streamers(c: Canvas, t: Double) {
        val ribbonColors = intArrayOf(Tint.gold, Tint.teal, Tint.rose, Tint.violet)
        val w = W / 4
        stroke.strokeCap = Paint.Cap.ROUND
        for (row in 0..1) {
            val top = if (row == 0) 6f else 26f
            val depth = if (row == 0) 70f else 52f
            val width = if (row == 0) 7f else 5f
            val count = if (row == 0) 4 else 5
            val half = if (row == 0) 14f else 11f
            val len = if (row == 0) 34f else 26f
            val phase = row * 1.3
            for (i in 0 until count) {
                val x0 = if (row == 0) i * w else i * w - w / 2
                val sway = (sin(t * 0.7 + i + phase) * 6).toFloat()
                val ax = x0
                val bx = x0 + w
                val kx = x0 + w / 2 + sway
                val ky = top + depth * 2
                path.reset()
                path.moveTo(ax, top)
                path.quadTo(kx, ky, bx, top)
                stroke.color = Tint.a(ribbonColors[(i + row * 2) % 4], 0.9)
                stroke.strokeWidth = width
                c.drawPath(path, stroke)
                for (k in 1..6) {
                    val q = k / 7f
                    val px = (1 - q) * (1 - q) * ax + 2 * (1 - q) * q * kx + q * q * bx
                    val py = (1 - q) * (1 - q) * top + 2 * (1 - q) * q * ky + q * q * top
                    val dx = 2 * (1 - q) * (kx - ax) + 2 * q * (bx - kx)
                    val dy = 2 * (1 - q) * (ky - top) + 2 * q * (top - ky)
                    val angle = atan2(dy.toDouble(), dx.toDouble()) + sin(t * 2.1 + k * 0.9 + i + phase) * 0.12
                    c.save()
                    c.translate(px, py)
                    c.rotate(Math.toDegrees(angle).toFloat())
                    path.reset()
                    path.moveTo(-half, 0f)
                    path.lineTo(half, 0f)
                    path.lineTo(0f, len)
                    path.close()
                    fill.color = Tint.a(ribbonColors[(k + i + row) % 4], 0.95)
                    c.drawPath(path, fill)
                    stroke.color = Tint.a(Tint.white, 0.25)
                    stroke.strokeWidth = 1f
                    c.drawPath(path, stroke)
                    c.restore()
                }
            }
        }
        stroke.strokeCap = Paint.Cap.BUTT
    }

    // Christmas

    private val flake: Bitmap by lazy { softDot(32) }
    private val softDotPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val bulbPaints: Array<Paint> by lazy {
        intArrayOf(Tint.rgb(1.0, 0.25, 0.20), Tint.rgb(1.0, 0.76, 0.30), Tint.rgb(0.30, 0.88, 0.46), Tint.rgb(0.40, 0.68, 1.0))
            .map { color ->
                Paint(Paint.FILTER_BITMAP_FLAG).apply {
                    colorFilter = PorterDuffColorFilter(color, PorterDuff.Mode.SRC_IN)
                }
            }.toTypedArray()
    }

    /** A white dot that fades out to its edge; snowflakes and the bulbs' light are drawn with it. */
    private fun softDot(size: Int): Bitmap {
        val b = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val r = size / 2f
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.shader = RadialGradient(
            r, r, r, intArrayOf(Tint.white, Tint.a(Tint.white, 0.55), Tint.a(Tint.white, 0.0)),
            floatArrayOf(0f, 0.4f, 1f), Shader.TileMode.CLAMP,
        )
        Canvas(b).drawCircle(r, r, r, p)
        return b
    }

    /** Snow falling behind the sign's cards: far flakes small, faint and slow, near ones larger. */
    private fun snow(c: Canvas, t: Double) {
        val rng = SeededRandom(25)
        for (i in 0 until 90) {
            val near = rng.next()
            val size = 5 + near * near * 13
            val speed = 26 + near * 62
            val x0 = rng.next() * (W + 80)
            val y0 = rng.next() * (H + 40)
            val sway = rng.next() * 6.28
            val x = (x0 + sin(t * (0.25 + near * 0.3) + sway) * (14 + near * 26) + t * 6) % (W + 80) - 40
            val y = (y0 + t * speed) % (H + 40) - 20
            softDotPaint.alpha = (55 + near * 120).toInt()
            rect.set((x - size / 2).toFloat(), (y - size / 2).toFloat(), (x + size / 2).toFloat(), (y + size / 2).toFloat())
            c.drawBitmap(flake, null, rect, softDotPaint)
        }
    }

    /**
     * The evergreen garland in the streamers' place; its bulbs glow and dim in turn. False when its
     * picture couldn't be opened, so the streamers go up instead.
     */
    private fun garland(c: Canvas, t: Double): Boolean {
        val picture = garland ?: return false
        // It hangs there all December, so it slides a little from side to side, very slowly: no bulb or
        // bow sits on the same spot of the panel for the month.
        val left = (sin(t / 41) * 14 - 16).toFloat()
        val wide = W + 32
        rect.set(left, 0f, left + wide, 150f)
        c.drawBitmap(picture, null, rect, bitmapPaint)
        // The bulbs hang where Art/christmas_art.py drew them: 4 swags, 6 bulbs on each.
        for (i in 0 until 4) {
            for (n in 1..6) {
                val q = n / 7.0
                val x = left + (i + q) * wide / 4
                val y = 6 + 200 * q * (1 - q) + 25
                val beat = 0.5 + 0.5 * sin(t * 1.4 + (n + i) % 4 * PI / 2 + i * 0.7)
                val paint = bulbPaints[(n + i) % 4]
                val r = 18 + 14 * beat
                paint.alpha = (60 + 130 * beat).toInt()
                rect.set((x - r).toFloat(), (y - r).toFloat(), (x + r).toFloat(), (y + r).toFloat())
                c.drawBitmap(flake, null, rect, paint)
            }
        }
        return true
    }

    /** The moving line along the bottom. */
    private fun tickerBar(c: Canvas, t: Double) {
        val y = H - 64f
        fill.color = Tint.a(Tint.deep, 0.85)
        c.drawRect(0f, y, W, H, fill)
        fill.color = Tint.a(Tint.gold, 0.6)
        c.drawRect(0f, y, W, y + 2f, fill)
        val loop = tickerWidth + 120f
        if (loop <= 120f) return
        var x = -((t * 70) % loop).toFloat()
        val baseline = y + (64f - ink.height(28f, Face.medium)) / 2 + ink.rise(28f, Face.medium)
        while (x < W) {
            if (x + tickerWidth > 0) ink.at(c, ticker, x, baseline, 28f, Face.medium, Tint.white)
            x += loop
        }
    }

    private fun held(c: Canvas) {
        val textW = ink.width("Held", 24f, Face.medium)
        val x = W - 30f - textW
        val top = 30f + (if (model.settings.streamers) 56f else 0f)
        ink.line(c, "Held", x, top, 24f, Face.medium, Tint.dim)
        fill.color = Tint.dim
        c.drawRect(x - 26f, top + 6f, x - 20f, top + 24f, fill)
        c.drawRect(x - 15f, top + 6f, x - 9f, top + 24f, fill)
    }
}
