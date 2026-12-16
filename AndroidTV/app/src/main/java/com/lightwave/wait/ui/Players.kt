package com.lightwave.wait.ui

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.KeyEvent
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import com.lightwave.wait.core.AppModel
import com.lightwave.wait.core.CueBuilder
import com.lightwave.wait.core.CueCursor
import com.lightwave.wait.core.MediaStore
import com.lightwave.wait.core.ShowItem
import java.io.File
import java.util.Locale

/**
 * One video, shown at its own shape inside whatever box it is given. A stream link is kept alive:
 * when it fails it is opened again after a while, for as long as the pane is on screen.
 */
class VideoPane(context: Context) : FrameLayout(context) {
    private val surface = SurfaceView(context)
    private val main = Handler(Looper.getMainLooper())
    private var videoW = 0
    private var videoH = 0
    private var ratio = 1f
    private var volume = 1f

    /** The stream address being kept alive; null for a file, which is played once. */
    private var link: String? = null
    private var asHls = false
    /** How the link last played: as HLS or not. Null until it has played at all. */
    private var goodMode: Boolean? = null
    /** A failed link is due another try. */
    private var waiting = false
    /** The app is not in front: nothing plays and nothing is retried. */
    private var held = false
    private var resumeOnReturn = false

    var player: ExoPlayer? = null
        private set
    /** Why the video isn't playing, in a few words. */
    var onError: ((String) -> Unit)? = null
    /** Playing, paused, loading or ended: something about playback changed. */
    var onState: (() -> Unit)? = null

    init {
        setBackgroundColor(Color.BLACK)
        addView(surface, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT, Gravity.CENTER))
    }

    /** Plays a file once (or round and round). */
    fun play(item: MediaItem, loop: Boolean, volume: Float) {
        forgetLink()
        this.volume = volume
        start(item, loop)
    }

    /** Plays a stream address and keeps trying when it fails. */
    fun playLink(address: String, volume: Float) {
        forgetLink()
        this.volume = volume
        link = address
        startLink()
    }

    fun setVolume(value: Float) {
        volume = value
        player?.setVolume(value)
    }

    /** The app left the front: stop the picture and the sound, and hold any retry. */
    fun hold() {
        if (held) return
        held = true
        main.removeCallbacks(retry)
        val p = player
        resumeOnReturn = p != null && p.playWhenReady
        p?.setPlayWhenReady(false)
    }

    /** The app is back in front. */
    fun unhold() {
        if (!held) return
        held = false
        if (waiting) main.post(retry) else if (resumeOnReturn) player?.setPlayWhenReady(true)
        resumeOnReturn = false
    }

    fun release() {
        forgetLink()
        resumeOnReturn = false
        drop()
    }

    private fun forgetLink() {
        main.removeCallbacks(retry)
        link = null
        asHls = false
        goodMode = null
        waiting = false
    }

    private fun drop() {
        val p = player ?: return
        player = null
        try { p.release() } catch (e: Exception) { }
    }

    private fun startLink() {
        val address = link ?: return
        val item = if (asHls) MediaItem.Builder().setUri(address).setMimeType(MimeTypes.APPLICATION_M3U8).build()
        else MediaItem.fromUri(address)
        start(item, loop = false)
    }

    private val retry = Runnable {
        if (waiting && !held && link != null) {
            waiting = false
            startLink()
        }
    }

    private fun start(item: MediaItem, loop: Boolean) {
        drop()
        try {
            // Decoder fallback: when the TV's first-choice decoder is busy or fails, the next one is used.
            val p = ExoPlayer.Builder(context, DefaultRenderersFactory(context).setEnableDecoderFallback(true)).build()
            player = p
            p.addListener(object : Player.Listener {
                override fun onVideoSizeChanged(videoSize: VideoSize) {
                    if (player !== p) return
                    videoW = videoSize.width
                    videoH = videoSize.height
                    ratio = if (videoSize.pixelWidthHeightRatio > 0f) videoSize.pixelWidthHeightRatio else 1f
                    fit()
                }

                override fun onPlayerError(error: PlaybackException) {
                    if (player === p) failed(describe(error))
                }

                override fun onPlaybackStateChanged(playbackState: Int) {
                    if (player !== p) return
                    if (playbackState == Player.STATE_READY && link != null) goodMode = asHls
                    onState?.invoke()
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    if (player === p) onState?.invoke()
                }
            })
            p.setVideoSurfaceView(surface)
            p.setRepeatMode(if (loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF)
            p.setVolume(volume)
            p.setMediaItem(item)
            p.prepare()
            p.setPlayWhenReady(true)
        } catch (e: Exception) {
            // A kind of video this app has no player for is refused right here.
            drop()
            failed("this kind of video can't be played here")
        }
    }

    private fun failed(reason: String) {
        val address = link
        if (address == null) {
            onError?.invoke(reason)
            return
        }
        val named = address.substringBefore('?').endsWith(".m3u8", ignoreCase = true)
        waiting = true
        main.removeCallbacks(retry)
        if (goodMode == null && !asHls && !named) {
            // An HLS address that doesn't end in .m3u8 isn't recognised by its name: open it as HLS.
            // Not from inside the failed player's own callback.
            asHls = true
            if (!held) main.post(retry)
        } else {
            onError?.invoke(reason)
            asHls = goodMode ?: false
            if (!held) main.postDelayed(retry, RETRY_MS)
        }
    }

    private fun describe(error: PlaybackException): String {
        val name = error.errorCodeName.removePrefix("ERROR_CODE_").replace('_', ' ').lowercase(Locale.US)
        return if (name.isEmpty()) "error ${error.errorCode}" else name
    }

    private fun fit() {
        val w = width
        val h = height
        if (w <= 0 || h <= 0 || videoW <= 0 || videoH <= 0) return
        val aspect = videoW * ratio / videoH
        var sw = w
        var sh = Math.round(w / aspect)
        if (sh > h) {
            sh = h
            sw = Math.round(h * aspect)
        }
        val lp = surface.layoutParams as LayoutParams
        if (lp.width != sw || lp.height != sh) {
            lp.width = sw
            lp.height = sh
            lp.gravity = Gravity.CENTER
            surface.layoutParams = lp
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        post { fit() }
    }

    companion object {
        /** How long a failed stream waits before it is opened again. */
        private const val RETRY_MS = 20_000L
    }
}

/** What the show and stream players share: the picture, a message, and the remote's play keys. */
abstract class PlayerScreen(context: Context) : FrameLayout(context), RouteView {
    protected val unit = Ui.unit(context)
    protected val main = Handler(Looper.getMainLooper())
    protected val pane = VideoPane(context)
    protected val message: TextView = Ui.text(context, unit, 36f, Tint.dim, Face.medium)
    private val bar: TextView = Ui.text(context, unit, 26f, Tint.white, Face.medium)
    private var barUntil = 0L

    override val view: View get() = this

    init {
        setBackgroundColor(Color.BLACK)
        isFocusable = true
        isFocusableInTouchMode = true
        addView(pane, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        message.gravity = Gravity.CENTER
        val side = Math.round(120 * unit)
        message.setPadding(side, 0, side, 0)
        addView(message, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        bar.background = Ui.box(Tint.a(Color.BLACK, 0.6), 30f * unit)
        bar.setPadding(Math.round(26 * unit), Math.round(12 * unit), Math.round(26 * unit), Math.round(12 * unit))
        bar.visibility = View.GONE
        val lp = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL)
        lp.bottomMargin = Math.round(60 * unit)
        addView(bar, lp)
        pane.onState = { stateChanged() }
        // A tap pauses and plays, like OK on the remote.
        setOnClickListener { toggle() }
    }

    protected open fun stateChanged() {
        updateBar()
    }

    private val barTick = object : Runnable {
        override fun run() {
            updateBar()
            if (bar.visibility == View.VISIBLE) main.postDelayed(this, 500)
        }
    }

    protected fun showBar() {
        barUntil = System.currentTimeMillis() + 3_000
        main.removeCallbacks(barTick)
        barTick.run()
    }

    private fun updateBar() {
        val p = pane.player
        if (p == null) {
            bar.visibility = View.GONE
            return
        }
        val state = p.playbackState
        val ended = state == Player.STATE_ENDED
        val paused = !p.playWhenReady && state != Player.STATE_IDLE
        if (!ended && !paused && System.currentTimeMillis() > barUntil) {
            bar.visibility = View.GONE
            return
        }
        val word = if (ended) "Finished" else if (paused) "Paused" else "Playing"
        val length = p.duration
        val live = p.isCurrentMediaItemLive
        bar.text = when {
            live -> "$word  ·  Live"
            length == C.TIME_UNSET || length <= 0 -> "$word  ·  ${Ui.clock(p.currentPosition)}"
            else -> "$word  ·  ${Ui.clock(p.currentPosition)} / ${Ui.clock(length)}"
        }
        if (bar.visibility != View.VISIBLE) {
            bar.visibility = View.VISIBLE
            main.removeCallbacks(barTick)
            main.postDelayed(barTick, 500)
        }
    }

    private fun toggle() {
        val p = pane.player ?: return
        if (p.playbackState == Player.STATE_ENDED) {
            p.seekTo(0)
            p.setPlayWhenReady(true)
        } else {
            p.setPlayWhenReady(!p.playWhenReady)
        }
        showBar()
    }

    private fun skip(seconds: Int) {
        val p = pane.player ?: return
        if (!p.isCurrentMediaItemSeekable || p.isCurrentMediaItemLive) return
        var to = p.currentPosition + seconds * 1000L
        val length = p.duration
        if (length != C.TIME_UNSET && length > 0) to = minOf(to, length - 500)
        p.seekTo(maxOf(0L, to))
        showBar()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_SPACE -> if (event.repeatCount == 0) toggle()
            KeyEvent.KEYCODE_MEDIA_PLAY -> { pane.player?.setPlayWhenReady(true); showBar() }
            KeyEvent.KEYCODE_MEDIA_PAUSE -> { pane.player?.setPlayWhenReady(false); showBar() }
            KeyEvent.KEYCODE_DPAD_RIGHT -> skip(10)
            KeyEvent.KEYCODE_DPAD_LEFT -> skip(-10)
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> skip(30)
            KeyEvent.KEYCODE_MEDIA_REWIND -> skip(-30)
            else -> return super.onKeyDown(keyCode, event)
        }
        return true
    }

    override fun onPause() {
        pane.hold()
    }

    override fun onResume() {
        pane.unhold()
    }

    override fun onHidden() {
        main.removeCallbacksAndMessages(null)
        pane.release()
    }
}

/** Plays a show's video and fires its band cues at the transmitter as the video reaches them. */
class ShowPlayerView(context: Context, private val model: AppModel, private val showId: String) : PlayerScreen(context) {
    private val badge: TextView = Ui.text(context, unit, 22f, Tint.gold, Face.medium)
    private var cursor: CueCursor? = null
    private var cueTotal = 0
    private var cuesSent = 0
    private var problem: String? = null
    private var ticking = false

    init {
        badge.background = Ui.box(Tint.a(Color.BLACK, 0.55), 40f * unit)
        badge.setPadding(Math.round(18 * unit), Math.round(10 * unit), Math.round(18 * unit), Math.round(10 * unit))
        badge.visibility = View.GONE
        val lp = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END)
        lp.topMargin = Math.round(50 * unit)
        lp.rightMargin = Math.round(50 * unit)
        addView(badge, lp)
        pane.onError = { why -> message.text = "Couldn't play this show ($why)" }
    }

    override fun onShown() {
        val show = model.store.show(showId)
        val file = videoFile(show)
        if (show == null || file == null) {
            message.text = "That show isn't on this TV"
            return
        }
        message.text = ""
        pane.play(MediaItem.fromUri(Uri.fromFile(file)), loop = false, volume = 1f)
        loadCues(show)
    }

    private fun videoFile(show: ShowItem?): File? {
        val name = show?.videoFile ?: return null
        if (!MediaStore.isPlainName(name)) return null
        val file = model.media.showFile(name)
        return if (file.isFile) file else null
    }

    private fun loadCues(show: ShowItem) {
        val name = show.cueFile
        if (name == null || !MediaStore.isPlainName(name)) {
            updateBadge()
            return
        }
        val file = model.media.showFile(name)
        val offset = show.cueOffset
        Thread({
            val cues = try {
                if (file.isFile) CueBuilder.build(file.readText(Charsets.UTF_8)).cues else null
            } catch (e: Exception) {
                null
            }
            main.post {
                when {
                    cues == null -> problem = "The capture log is missing on this TV"
                    cues.isEmpty() -> problem = "The capture log has no packets"
                    else -> {
                        cueTotal = cues.size
                        cursor = CueCursor(cues, offset)
                    }
                }
                updateBadge()
                stateChanged()
            }
        }, "cues").start()
    }

    private val cueTick = object : Runnable {
        override fun run() {
            val p = pane.player
            if (p == null || !p.isPlaying) {
                ticking = false
                return
            }
            val cue = cursor?.advance(p.currentPosition / 1000.0)
            if (cue != null && model.transmitter.send(cue.hex, cue.durationMs)) {
                cuesSent += 1
                updateBadge()
            }
            main.postDelayed(this, 50)
        }
    }

    override fun stateChanged() {
        super.stateChanged()
        if (pane.player?.isPlaying == true && !ticking && cursor != null) {
            ticking = true
            main.post(cueTick)
        }
    }

    private fun updateBadge() {
        val show = model.store.show(showId)
        val p = problem
        if (p == null && (show == null || show.cueCount <= 0) && cueTotal == 0) {
            badge.visibility = View.GONE
            return
        }
        val linked = model.transmitter.isReady
        badge.text = p ?: if (!linked) "Bands: transmitter not linked" else "Bands: $cuesSent of $cueTotal cues"
        badge.setTextColor(if (linked && p == null) Tint.teal else Tint.gold)
        badge.visibility = View.VISIBLE
    }

    override fun refresh() {
        // The phone may have nudged the cue timing while the show plays.
        model.store.show(showId)?.let { cursor?.offset = it.cueOffset }
        updateBadge()
    }
}

/** Plays one stream link (HLS and plain video addresses; YouTube links are handed to YouTube). */
class StreamPlayerView(context: Context, private val model: AppModel, private val streamId: String) : PlayerScreen(context) {
    override fun onShown() {
        val stream = model.settings.streams.firstOrNull { it.id == streamId }
        if (stream == null) {
            message.text = "That stream was removed"
            return
        }
        message.text = "Loading ${stream.name}…"
        pane.onError = { why -> message.text = "Couldn't play ${stream.name} ($why). Trying again…" }
        pane.playLink(stream.url.trim(), volume = 1f)
    }

    override fun stateChanged() {
        super.stateChanged()
        if (pane.player?.playbackState == Player.STATE_READY) message.text = ""
    }
}

/** Up to four streams or shows side by side; the one the remote is on has the sound. */
class MultiviewView(context: Context, private val model: AppModel) : ViewGroup(context), RouteView {
    /** A stream link, or a show's video file, which loops. */
    private class Item(val id: String, val name: String, val link: String?, val file: File?)

    private inner class Cell(val item: Item) : FrameLayout(context) {
        val pane = VideoPane(context)
        val label: TextView = Ui.text(context, unit, 20f, Tint.white, Face.medium)
        val problem: TextView = Ui.text(context, unit, 24f, Tint.dim, Face.medium)

        init {
            isFocusable = true
            isFocusableInTouchMode = true
            addView(pane, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            problem.gravity = Gravity.CENTER
            addView(problem, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            val pad = Math.round(10 * unit)
            label.setPadding(pad, pad, pad, pad)
            label.setBackgroundColor(Tint.a(Color.BLACK, 0.5))
            addView(label, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.START))
            setOnFocusChangeListener { _, has -> if (has) giveSound(this) }
            setOnClickListener { requestFocus() }
            pane.onError = { why -> problem.text = "Couldn't play ${item.name} ($why)" }
            pane.onState = { if (pane.player?.playbackState == Player.STATE_READY) problem.text = "" }
        }
    }

    private val unit = Ui.unit(context)
    private val empty: TextView = Ui.text(context, unit, 36f, Tint.dim, Face.medium)
    private var cells: List<Cell> = emptyList()
    private var shownIds: List<String> = emptyList()
    private var sounding: Cell? = null
    private var live = false

    override val view: View get() = this

    init {
        setBackgroundColor(Color.BLACK)
        empty.gravity = Gravity.CENTER
        empty.text = "Pick up to four streams or shows on your phone"
        addView(empty)
    }

    private fun items(): List<Item> {
        val s = model.settings
        val out = ArrayList<Item>()
        for (id in s.multiview) {
            val stream = s.streams.firstOrNull { it.id == id }
            if (stream != null) {
                if (!stream.isYouTube) out.add(Item(id, stream.name, stream.url.trim(), null))
                continue
            }
            val show = model.store.show(id) ?: continue
            val name = show.videoFile ?: continue
            if (!MediaStore.isPlainName(name)) continue
            val file = model.media.showFile(name)
            if (file.isFile) out.add(Item(id, show.name, null, file))
        }
        return out.take(4)
    }

    private fun build() {
        val list = items()
        val ids = list.map { it.id }
        if (ids == shownIds && cells.size == list.size) return
        shownIds = ids
        for (c in cells) {
            c.pane.release()
            removeView(c)
        }
        sounding = null
        cells = list.map { Cell(it) }
        for (c in cells) {
            addView(c)
            val link = c.item.link
            val file = c.item.file
            if (link != null) c.pane.playLink(link, 0f)
            else if (file != null) c.pane.play(MediaItem.fromUri(Uri.fromFile(file)), loop = true, volume = 0f)
        }
        empty.visibility = if (cells.isEmpty()) View.VISIBLE else View.GONE
        cells.firstOrNull()?.let {
            giveSound(it)
            it.requestFocus()
        }
        requestLayout()
    }

    private fun giveSound(cell: Cell) {
        sounding = cell
        for (c in cells) {
            c.pane.setVolume(if (c === cell) 1f else 0f)
            c.label.text = if (c === cell) "${c.item.name}  •  sound" else c.item.name
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        empty.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h, MeasureSpec.AT_MOST))
        val n = cells.size
        if (n == 0) return
        val size = cellSize(w, h, n)
        for (c in cells) {
            c.measure(MeasureSpec.makeMeasureSpec(size[0], MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(size[1], MeasureSpec.EXACTLY))
        }
    }

    /** Width and height of one 16:9 cell: one column for a single video, two otherwise. */
    private fun cellSize(w: Int, h: Int, n: Int): IntArray {
        val pad = Math.round(20 * unit)
        val gap = Math.round(8 * unit)
        val cols = if (n == 1) 1 else 2
        val rows = (n + cols - 1) / cols
        val byWidth = (w - 2 * pad - gap * (cols - 1)) / cols
        val byHeight = ((h - 2 * pad - gap * (rows - 1)) / rows) * 16 / 9
        val cw = maxOf(1, minOf(byWidth, byHeight))
        return intArrayOf(cw, cw * 9 / 16)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = r - l
        val h = b - t
        val eh = empty.measuredHeight
        empty.layout(0, (h - eh) / 2, w, (h + eh) / 2)
        val n = cells.size
        if (n == 0) return
        val gap = Math.round(8 * unit)
        val cols = if (n == 1) 1 else 2
        val rows = (n + cols - 1) / cols
        val size = cellSize(w, h, n)
        val left = (w - (size[0] * cols + gap * (cols - 1))) / 2
        val top = (h - (size[1] * rows + gap * (rows - 1))) / 2
        for ((i, c) in cells.withIndex()) {
            val x = left + (i % cols) * (size[0] + gap)
            val y = top + (i / cols) * (size[1] + gap)
            c.layout(x, y, x + size[0], y + size[1])
        }
    }

    override fun onShown() {
        live = true
        build()
    }

    override fun refresh() {
        if (live) build()
    }

    override fun onHidden() {
        live = false
        for (c in cells) {
            c.pane.release()
            removeView(c)
        }
        cells = emptyList()
        shownIds = emptyList()
        sounding = null
    }

    override fun onPause() {
        for (c in cells) c.pane.hold()
    }

    override fun onResume() {
        for (c in cells) c.pane.unhold()
    }
}
