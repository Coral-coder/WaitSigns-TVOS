package com.lightwave.wait.ui

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewTreeObserver
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.lightwave.wait.ParkPulseApp
import com.lightwave.wait.core.Route

/**
 * The menu: what to watch, and the handful of settings a remote can reach. Everything that needs
 * typing is done on the phone page, opened by the QR code on the Setup tab.
 */
class MenuView(context: Context, private val app: ParkPulseApp) : FrameLayout(context), RouteView {
    private val model = app.model
    private val unit = Ui.unit(context)
    private val binders = ArrayList<() -> Unit>()

    private val watchTab: TextView
    private val setupTab: TextView
    private val watchPage: ScrollView
    private val setupPage: LinearLayout
    private val notice: TextView
    private lateinit var signButton: Row
    private lateinit var showsBox: LinearLayout
    private lateinit var streamsBox: LinearLayout
    private lateinit var qr: ImageView

    private var onSetup = false
    private var showsShape: Any? = null
    private var streamsShape: Any? = null
    private var qrText: String? = null
    private var lastTag: String? = null
    private var live = false

    override val view: View get() = this

    private fun px(v: Float): Int = Math.round(v * unit)

    private val focusWatcher = ViewTreeObserver.OnGlobalFocusChangeListener { _, now ->
        val tag = now?.tag
        if (live && tag is String) lastTag = tag
    }

    /** A focusable line: a title, a smaller line under it, and a value at the right. */
    private inner class Row(tag: String, title: String, tall: Boolean = false, onClick: () -> Unit) : LinearLayout(context) {
        val title: TextView = Ui.text(context, unit, if (tall) 34f else 28f, Tint.white, Face.medium)
        val sub: TextView = Ui.text(context, unit, 20f, Tint.dim)
        val value: TextView = Ui.text(context, unit, 26f, Tint.teal, Face.bold)

        init {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            this.tag = tag
            background = Ui.buttonBackground(unit)
            val h = px(28f)
            val v = px(if (tall) 30f else 16f)
            setPadding(h, v, h, v)
            isFocusable = true
            isClickable = true
            setOnClickListener { onClick() }

            val words = LinearLayout(context)
            words.orientation = VERTICAL
            words.isDuplicateParentStateEnabled = true
            this.title.text = title
            this.title.setTextColor(Ui.buttonTextColors())
            this.title.isDuplicateParentStateEnabled = true
            this.title.maxLines = 2
            sub.setTextColor(quiet(Tint.dim))
            sub.isDuplicateParentStateEnabled = true
            sub.visibility = View.GONE
            words.addView(this.title)
            words.addView(sub)
            addView(words, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

            value.setTextColor(quiet(Tint.teal))
            value.isDuplicateParentStateEnabled = true
            value.visibility = View.GONE
            val lp = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT)
            lp.leftMargin = px(20f)
            addView(value, lp)
        }

        fun sub(text: String?) {
            sub.text = text ?: ""
            sub.visibility = if (text.isNullOrEmpty()) View.GONE else View.VISIBLE
        }

        fun value(text: String?) {
            value.text = text ?: ""
            value.visibility = if (text.isNullOrEmpty()) View.GONE else View.VISIBLE
        }
    }

    /** A colour that turns dark when its button is gold under the remote. */
    private fun quiet(color: Int): ColorStateList = ColorStateList(
        arrayOf(
            intArrayOf(android.R.attr.state_focused),
            intArrayOf(android.R.attr.state_pressed),
            intArrayOf(-android.R.attr.state_enabled),
            intArrayOf(),
        ),
        intArrayOf(Tint.deep, Tint.deep, Tint.a(color, 0.5), color),
    )

    init {
        background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(Tint.night, Tint.deep))

        val frame = LinearLayout(context)
        frame.orientation = LinearLayout.VERTICAL
        frame.setPadding(px(60f), px(40f), px(60f), px(40f))
        addView(frame, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Top line: the name, and the two tabs.
        val top = LinearLayout(context)
        top.orientation = LinearLayout.HORIZONTAL
        top.gravity = Gravity.CENTER_VERTICAL
        val name = Ui.text(context, unit, 44f, Tint.gold, Face.heavy)
        name.text = "Park Pulse"
        top.addView(name, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        watchTab = tab("tab.watch", "Watch") { pick(false) }
        setupTab = tab("tab.setup", "Setup") { pick(true) }
        top.addView(watchTab)
        val gap = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT)
        gap.leftMargin = px(16f)
        top.addView(setupTab, gap)
        frame.addView(top)

        val pages = FrameLayout(context)
        val pagesLp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
        pagesLp.topMargin = px(30f)
        frame.addView(pages, pagesLp)

        watchPage = buildWatch()
        setupPage = buildSetup()
        pages.addView(watchPage, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        pages.addView(setupPage, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        notice = Ui.text(context, unit, 26f, Tint.white, Face.medium)
        notice.background = Ui.box(Tint.a(Color.BLACK, 0.7), 40f * unit)
        notice.setPadding(px(30f), px(16f), px(30f), px(16f))
        notice.visibility = View.GONE
        val noticeLp = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL)
        noticeLp.bottomMargin = px(40f)
        addView(notice, noticeLp)

        pick(false)
    }

    private fun tab(tag: String, label: String, onClick: () -> Unit): TextView {
        val b = Ui.button(context, unit, label, 28f, onClick)
        b.tag = tag
        b.setPadding(px(34f), px(14f), px(34f), px(14f))
        return b
    }

    private fun pick(setup: Boolean) {
        onSetup = setup
        watchTab.isSelected = !setup
        setupTab.isSelected = setup
        watchPage.visibility = if (setup) View.GONE else View.VISIBLE
        setupPage.visibility = if (setup) View.VISIBLE else View.GONE
    }

    private fun heading(text: String): TextView {
        val t = Ui.text(context, unit, 30f, Tint.gold, Face.bold)
        t.text = text
        return t
    }

    private fun note(): TextView {
        val t = Ui.text(context, unit, 24f, Tint.dim)
        t.setLineSpacing(0f, 1.15f)
        return t
    }

    private fun LinearLayout.add(v: View, top: Float = 12f, width: Int = LinearLayout.LayoutParams.MATCH_PARENT) {
        val lp = LinearLayout.LayoutParams(width, LinearLayout.LayoutParams.WRAP_CONTENT)
        lp.topMargin = px(top)
        addView(v, lp)
    }

    // Watch

    private fun buildWatch(): ScrollView {
        val scroll = ScrollView(context)
        scroll.isVerticalScrollBarEnabled = false
        scroll.clipToPadding = false
        val col = LinearLayout(context)
        col.orientation = LinearLayout.VERTICAL
        col.setPadding(0, 0, 0, px(80f))
        scroll.addView(col, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val big = LinearLayout(context)
        big.orientation = LinearLayout.HORIZONTAL
        signButton = Row("watch.sign", "Sign", tall = true) { model.route = Route.Sign }
        signButton.sub("Waits, characters, map, hours, countdown and photos")
        val multi = Row("watch.multiview", "Multiview", tall = true) { model.route = Route.Multiview }
        binders.add {
            val n = model.settings.multiview.size
            multi.isEnabled = n > 0
            multi.isFocusable = n > 0
            multi.sub(if (n > 0) "$n side by side" else "Pick up to four streams or shows on your phone")
        }
        big.addView(signButton, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        val right = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f)
        right.leftMargin = px(24f)
        big.addView(multi, right)
        col.addView(big)

        // The yule log, any day of the year, and its two switches.
        val log = LinearLayout(context)
        log.orientation = LinearLayout.HORIZONTAL
        val open = Row("watch.yulelog", "Yule log", tall = true) { model.route = Route.YuleLog }
        open.sub("Stays on until you leave it. Up throws on a log")
        log.addView(open, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        val switches = LinearLayout(context)
        switches.orientation = LinearLayout.VERTICAL
        val half = toggle("yule.half", "Half speed", { model.yule.halfSpeed }) { model.yule.halfSpeed = it; refresh() }
        half.id = View.generateViewId()
        open.nextFocusRightId = half.id
        switches.addView(half)
        switches.add(toggle("yule.brand", "Brand on the logs", { model.yule.brand }) { model.yule.brand = it; refresh() })
        val switchesLp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        switchesLp.leftMargin = px(24f)
        log.addView(switches, switchesLp)
        col.add(log, top = 24f)

        val lists = LinearLayout(context)
        lists.orientation = LinearLayout.HORIZONTAL
        val showsCol = LinearLayout(context)
        showsCol.orientation = LinearLayout.VERTICAL
        showsCol.addView(heading("Shows"))
        showsBox = LinearLayout(context)
        showsBox.orientation = LinearLayout.VERTICAL
        showsCol.addView(showsBox)
        val streamsCol = LinearLayout(context)
        streamsCol.orientation = LinearLayout.VERTICAL
        streamsCol.addView(heading("Streams"))
        streamsBox = LinearLayout(context)
        streamsBox.orientation = LinearLayout.VERTICAL
        streamsCol.addView(streamsBox)
        lists.addView(showsCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        val streamsLp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        streamsLp.leftMargin = px(24f)
        lists.addView(streamsCol, streamsLp)
        col.add(lists, top = 40f)

        binders.add { fillShows() }
        binders.add { fillStreams() }
        return scroll
    }

    private fun fillShows() {
        val all = model.store.shows
        val playable = all.filter { model.media.fileExists(it.videoFile) }
        val shape = listOf(all.size, playable.map { Triple(it.id, it.name, it.cueCount) })
        if (shape == showsShape) return
        showsShape = shape
        showsBox.removeAllViews()
        if (playable.isEmpty()) {
            val t = note()
            t.text = if (all.isEmpty()) "Add shows from your phone."
            else "Show videos are missing on this TV. Send them again from your phone."
            showsBox.add(t)
        }
        for (show in playable) {
            val id = show.id
            val row = Row("show.$id", show.name) { model.route = Route.Show(id) }
            row.sub(if (show.cueCount > 0) "${show.cueCount} band cues" else null)
            showsBox.add(row)
        }
        refocus()
    }

    private fun fillStreams() {
        val all = model.settings.streams
        if (all == streamsShape) return
        streamsShape = all
        streamsBox.removeAllViews()
        if (all.isEmpty()) {
            val t = note()
            t.text = "Add stream links from your phone."
            streamsBox.add(t)
        }
        for (stream in all) {
            val id = stream.id
            val row = Row("stream.$id", stream.name) { model.route = Route.Stream(id) }
            row.sub(if (stream.isYouTube) "Opens in YouTube" else null)
            streamsBox.add(row)
        }
        refocus()
    }

    /** After a list is rebuilt, put the remote back where it was, or somewhere sensible. */
    private fun refocus() {
        if (!live) return
        post {
            if (!live || findFocus() != null) return@post
            val back = lastTag?.let { findViewWithTag<View>(it) }
            if (back == null || !back.isShown || !back.requestFocus()) firstFocus()
        }
    }

    private fun firstFocus() {
        if (onSetup) setupTab.requestFocus() else signButton.requestFocus()
    }

    // Setup

    private fun buildSetup(): LinearLayout {
        val page = LinearLayout(context)
        page.orientation = LinearLayout.HORIZONTAL

        // The phone link.
        val phone = LinearLayout(context)
        phone.orientation = LinearLayout.VERTICAL
        phone.gravity = Gravity.CENTER_HORIZONTAL
        val phoneTitle = heading("Set up from your phone")
        phoneTitle.gravity = Gravity.CENTER
        phone.addView(phoneTitle)
        qr = ImageView(context)
        qr.background = Ui.box(Color.WHITE, 20f * unit)
        qr.setPadding(px(16f), px(16f), px(16f), px(16f))
        qr.scaleType = ImageView.ScaleType.FIT_CENTER
        val qrLp = LinearLayout.LayoutParams(px(360f), px(360f))
        qrLp.topMargin = px(24f)
        phone.addView(qr, qrLp)
        val address = Ui.text(context, unit, 28f, Tint.white, Face.medium)
        address.gravity = Gravity.CENTER
        phone.add(address, top = 24f)
        val code = Ui.text(context, unit, 40f, Tint.teal, Face.bold)
        code.gravity = Gravity.CENTER
        phone.add(code, top = 16f)
        val newCode = Row("setup.newcode", "New code") { model.newPin() }
        phone.add(newCode, top = 24f, width = px(300f))
        val waiting = note()
        waiting.gravity = Gravity.CENTER
        phone.add(waiting, top = 40f)
        binders.add {
            val url = app.controlUrl
            val port = app.server.port
            val ip = app.address
            if (url != null && port != null && ip != null) {
                showQr(url)
                address.text = "http://$ip:$port"
                code.text = "Code ${model.settings.pin}"
                for (v in listOf(qr, address, code, newCode)) v.visibility = View.VISIBLE
                waiting.visibility = View.GONE
            } else {
                for (v in listOf(qr, address, code, newCode)) v.visibility = View.GONE
                waiting.visibility = View.VISIBLE
                waiting.text = app.server.problem
                    ?: if (port == null) "Starting…" else "This TV isn't on a network yet"
            }
        }
        page.addView(phone, LinearLayout.LayoutParams(px(520f), LinearLayout.LayoutParams.MATCH_PARENT))

        // The settings a remote can reach.
        val scroll = ScrollView(context)
        scroll.isVerticalScrollBarEnabled = false
        scroll.clipToPadding = false
        val col = LinearLayout(context)
        col.orientation = LinearLayout.VERTICAL
        col.setPadding(0, 0, 0, px(80f))
        scroll.addView(col, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        val scrollLp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f)
        scrollLp.leftMargin = px(60f)
        page.addView(scroll, scrollLp)

        col.addView(heading("Sign"))
        col.add(toggle("sign.sort", "Longest waits first", { model.settings.sortByWait }) {
            model.settings = model.settings.copy(sortByWait = it)
        })
        col.add(toggle("sign.closed", "Hide closed rides", { model.settings.hideClosed }) {
            model.settings = model.settings.copy(hideClosed = it)
        })
        col.add(toggle("sign.streamers", "Streamers", { model.settings.streamers }) {
            model.settings = model.settings.copy(streamers = it)
        })
        col.add(toggle("sign.ticker", "Moving line of short waits and shows", { model.settings.ticker }) {
            model.settings = model.settings.copy(ticker = it)
        })
        col.add(toggle("sign.clock", "24-hour clock", { model.settings.use24Hour }) {
            model.settings = model.settings.copy(use24Hour = it)
        })
        val seconds = Row("sign.seconds", "Seconds per screen") {
            val steps = doubleArrayOf(8.0, 10.0, 15.0, 20.0, 30.0, 45.0, 60.0)
            val now = model.settings.secondsPerScreen
            model.settings = model.settings.copy(secondsPerScreen = steps.firstOrNull { it > now } ?: steps[0])
        }
        binders.add { seconds.value(model.settings.secondsPerScreen.toInt().toString()) }
        col.add(seconds)

        col.add(heading("Transmitter"), top = 40f)
        val linkState = note()
        col.add(linkState)
        val lastSent = Ui.text(context, unit, 20f, Tint.dim)
        col.add(lastSent, top = 6f)
        binders.add {
            linkState.text = app.link.stateLabel
            val last = app.link.lastSent
            lastSent.text = if (last != null) "Last sent $last" else ""
            lastSent.visibility = if (last != null) View.VISIBLE else View.GONE
        }
        col.add(toggle("link.auto", "Link when the app opens", { model.settings.autoConnectTransmitter }) {
            model.settings = model.settings.copy(autoConnectTransmitter = it)
            if (it) app.link.connect()
        })
        col.add(Row("link.link", "Link") { app.link.connect() })
        col.add(Row("link.forget", "Forget") { app.link.disconnect(forget = true) })

        col.add(heading("Parks"), top = 40f)
        val parks = note()
        col.add(parks)
        binders.add {
            val ids = model.parks.resolvedParkIds(model.settings.parkIds)
            parks.text = if (ids.isEmpty()) (model.parks.lastError ?: "Loading parks…")
            else ids.joinToString(", ") { model.parks.parkName(it) }
        }
        col.add(Row("parks.refresh", "Refresh now") { model.parks.refreshNow() })

        col.add(heading("Updates"), top = 40f)
        val version = note()
        col.add(version)
        val status = note()
        col.add(status, top = 6f)
        val update = Row("update.now", "Check now") {
            if (app.updater.found != null) app.updater.updateNow() else app.updater.checkNow()
        }
        col.add(update)
        col.add(toggle("update.auto", "Update by itself", { app.updater.auto }) { app.updater.auto = it })
        val reopen = Row("update.reopen", "Let Park Pulse come back by itself after an update") {
            val intent = app.updater.reopenSettings()
            if (intent != null) {
                try {
                    context.startActivity(intent)
                } catch (e: Exception) {
                    model.notice = "This TV has no setting for that"
                }
            }
        }
        reopen.sub("Opens this TV's setting for showing over other apps")
        col.add(reopen)
        binders.add {
            version.text = "Version ${app.updater.installedName} (${app.updater.installedCode})"
            val text = app.updater.status
            status.text = text
            status.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
            update.title.text = if (app.updater.found != null) "Update now" else "Check now"
            val can = app.updater.reopenSettings() != null
            if (!can && reopen.isFocused) update.requestFocus()
            reopen.visibility = if (can) View.VISIBLE else View.GONE
        }
        return page
    }

    private fun toggle(tag: String, label: String, get: () -> Boolean, set: (Boolean) -> Unit): Row {
        val row = Row(tag, label) { set(!get()) }
        binders.add {
            val on = get()
            row.value(if (on) "On" else "Off")
            row.value.alpha = if (on) 1f else 0.6f
        }
        return row
    }

    private fun showQr(text: String) {
        if (text == qrText) return
        qrText = text
        qr.setImageBitmap(
            try {
                val hints = mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 1)
                val grid = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, hints)
                // Whole pixels per square, so the code stays crisp.
                val scale = maxOf(1, px(328f) / grid.width)
                val w = grid.width * scale
                val h = grid.height * scale
                val pixels = IntArray(w * h)
                for (y in 0 until h) {
                    val gy = y / scale
                    for (x in 0 until w) pixels[y * w + x] = if (grid.get(x / scale, gy)) Color.BLACK else Color.WHITE
                }
                Bitmap.createBitmap(pixels, w, h, Bitmap.Config.RGB_565)
            } catch (e: Exception) {
                null
            }
        )
    }

    // RouteView

    override fun refresh() {
        for (b in binders) b()
        val text = model.notice
        notice.text = text ?: ""
        notice.visibility = if (text == null) View.GONE else View.VISIBLE
    }

    override fun onShown() {
        // Where the remote was when the menu was last left; read before anything moves it.
        val want = lastTag
        live = true
        viewTreeObserver.addOnGlobalFocusChangeListener(focusWatcher)
        refresh()
        post {
            if (!live) return@post
            val back = want?.let { findViewWithTag<View>(it) }
            if (back == null || !back.isShown || !back.requestFocus()) firstFocus()
        }
    }

    override fun onHidden() {
        live = false
        viewTreeObserver.removeOnGlobalFocusChangeListener(focusWatcher)
    }

    override fun onResume() {
        // The network, or a permission, may have changed while another screen was in front.
        refresh()
    }
}
