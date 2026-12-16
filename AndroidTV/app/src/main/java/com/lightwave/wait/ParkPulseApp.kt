package com.lightwave.wait

import android.app.Application
import android.os.Handler
import android.os.Looper
import com.lightwave.wait.ble.TransmitterLink
import com.lightwave.wait.core.AppModel
import com.lightwave.wait.core.HttpRequest
import com.lightwave.wait.core.HttpResponse
import com.lightwave.wait.net.Advertiser
import com.lightwave.wait.net.ControlServer
import com.lightwave.wait.ui.Photos
import com.lightwave.wait.update.Updater
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/**
 * Holds what outlives a screen: the park data, the phone page's server, the transmitter link and
 * the updater. Nothing starts until the first screen opens, so a broadcast that wakes the app
 * (after an update, say) doesn't set all of it running in the background.
 */
class ParkPulseApp : Application() {
    val main = Handler(Looper.getMainLooper())

    lateinit var prefs: Prefs
        private set
    lateinit var link: TransmitterLink
        private set
    lateinit var model: AppModel
        private set
    lateinit var server: ControlServer
        private set
    lateinit var advertiser: Advertiser
        private set
    lateinit var updater: Updater
        private set

    private var started = false
    private var changePosted = false
    private var noticeShown: String? = null
    private var inFront = false

    /** The screen in front asks to hear when something it shows has changed. */
    var listener: (() -> Unit)? = null

    /** Set once the first screen has done what happens only when the app is opened. */
    var firstScreenDone = false

    val updaterIfStarted: Updater? get() = if (started) updater else null

    /** This TV's address on the home network, read when the app comes to the front and now and then after. */
    var address: String? = null
        private set

    /** What the phone opens: the page, with the code filled in. */
    val controlUrl: String?
        get() {
            val a = address ?: return null
            val p = server.port ?: return null
            return "http://$a:$p/?pin=${model.settings.pin}"
        }

    val version: String get() = updater.installedName

    fun start() {
        if (started) return
        prefs = Prefs(this)
        link = TransmitterLink(this, prefs)
        val page = lazy { assets.open("control.html").bufferedReader(Charsets.UTF_8).use { it.readText() } }
        model = AppModel(filesDir, prefs, link, { page.value }, { Photos.canOpen(it) })
        updater = Updater(this, prefs)
        advertiser = Advertiser(this)
        server = ControlServer(model.media.incomingDir, { model.media.freeSpace() }) { req -> onMain(req) }

        model.onChange = { changed() }
        link.onChange = { changed() }
        updater.onChange = { changed() }
        updater.canInterrupt = { !model.route.isVideo }
        // These two speak from their own threads.
        model.parks.onChange = { main.post { changed() } }
        server.onChange = {
            main.post {
                advertiser.update(server.port)
                changed()
            }
        }
        started = true
        model.start()
        server.start()
    }

    /** The phone's request, answered on the screen's thread, where the app's state lives. */
    private fun onMain(req: HttpRequest): HttpResponse {
        val task = FutureTask<HttpResponse> { model.handle(req) }
        main.post(task)
        return try {
            task.get(30, TimeUnit.SECONDS)
        } catch (e: Exception) {
            task.cancel(false)
            HttpResponse.error(503, "The TV is busy. Try again")
        }
    }

    /** Tells the screen in front, once, however many things changed in this moment. */
    fun changed() {
        if (changePosted) return
        changePosted = true
        main.post {
            changePosted = false
            val notice = model.notice
            if (notice != noticeShown) {
                noticeShown = notice
                main.removeCallbacks(clearNotice)
                if (notice != null) main.postDelayed(clearNotice, 8_000)
            }
            if (!model.route.isVideo) updater.screenFree()
            listener?.invoke()
        }
    }

    private val clearNotice = Runnable { model.notice = null }

    private val everyMinute = object : Runnable {
        override fun run() {
            if (!inFront) return
            updater.tick()
            main.postDelayed(this, 60_000)
        }
    }

    /** The network can come up, or change, after the app is already in front. */
    private val watchAddress = object : Runnable {
        override fun run() {
            if (!inFront) return
            val now = Advertiser.localAddress(this@ParkPulseApp)
            if (now != address) {
                address = now
                changed()
            }
            main.postDelayed(this, if (now == null) 5_000L else 60_000L)
        }
    }

    fun cameToFront() {
        inFront = true
        address = Advertiser.localAddress(this)
        model.parks.setActive(true)
        main.removeCallbacks(everyMinute)
        main.postDelayed(everyMinute, 60_000)
        main.removeCallbacks(watchAddress)
        main.postDelayed(watchAddress, 5_000)
        changed()
    }

    fun leftFront() {
        inFront = false
        main.removeCallbacks(everyMinute)
        main.removeCallbacks(watchAddress)
        model.parks.setActive(false)
        model.history.flush()
    }
}
