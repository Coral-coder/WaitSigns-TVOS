package com.lightwave.wait

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import com.lightwave.wait.core.Route
import com.lightwave.wait.ui.MenuView
import com.lightwave.wait.ui.MultiviewView
import com.lightwave.wait.ui.RouteView
import com.lightwave.wait.ui.ShowPlayerView
import com.lightwave.wait.ui.SignView
import com.lightwave.wait.ui.StreamPlayerView
import com.lightwave.wait.ui.Tint
import com.lightwave.wait.ui.YuleLogView
import java.io.File

/** The one screen: it shows whichever of the sign, the menu or a player the app is on. */
class MainActivity : Activity() {
    private lateinit var app: ParkPulseApp
    private lateinit var root: FrameLayout
    private var sign: SignView? = null
    private var menu: MenuView? = null
    /** Whether [menu] was made in the Christmas colours; it is made again once they have changed. */
    private var menuChristmas = false
    private var current: RouteView? = null
    private var shown: Route? = null
    private var resumed = false
    private var gone = false
    private val onAppChange: () -> Unit = { apply() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app = application as ParkPulseApp
        app.start()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        root = FrameLayout(this)
        root.setBackgroundColor(Tint.deep)
        setContentView(root)
        hideBars()

        app.link.askPermission = {
            if (Build.VERSION.SDK_INT >= 23 && !gone) requestPermissions(app.link.neededPermissions(), PERMISSION_REQUEST)
        }
        app.listener = onAppChange
        if (!app.firstScreenDone) {
            app.firstScreenDone = true
            if (app.model.settings.autoConnectTransmitter) app.link.connectAtLaunch()
        }
        apply()
    }

    /** Puts the right screen up for where the app is, or tells the one that is up to redraw. */
    private fun apply() {
        if (gone) return
        val model = app.model
        val route = model.route
        if (route is Route.Stream) {
            // A YouTube link can't be played here: it goes to the YouTube app, and the menu stays.
            val watch = model.settings.streams.firstOrNull { it.id == route.id }?.youTubeWatchUrl
            if (watch != null) {
                model.route = Route.Menu
                openYouTube(watch)
                return
            }
        }
        if (route == shown) {
            current?.refresh()
            return
        }
        val old = current
        if (old != null) {
            if (resumed) old.onPause()
            old.onHidden()
        }
        root.removeAllViews()
        val next: RouteView = when (route) {
            Route.Sign -> sign ?: SignView(this, model, File(cacheDir, "tiles"), "ParkPulseAndroidTV/${app.version}").also { sign = it }
            Route.Menu -> menu?.takeIf { menuChristmas == Tint.christmas } ?: MenuView(this, app).also {
                menu = it
                menuChristmas = Tint.christmas
            }
            Route.Multiview -> MultiviewView(this, model)
            Route.YuleLog -> YuleLogView(this, model)
            is Route.Show -> ShowPlayerView(this, model, route.id)
            is Route.Stream -> StreamPlayerView(this, model, route.id)
        }
        current = next
        shown = route
        root.addView(next.view, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        next.onShown()
        // Opened from the phone while another app is in front: nothing plays until this one is back.
        if (resumed) next.onResume() else next.onPause()
        next.view.requestFocus()
    }

    private fun openYouTube(watch: String) {
        val uri = Uri.parse(watch)
        for (pkg in arrayOf("com.google.android.youtube.tv", "com.google.android.youtube", null)) {
            val intent = Intent(Intent.ACTION_VIEW, uri)
            if (pkg != null) intent.setPackage(pkg)
            try {
                startActivity(intent)
                return
            } catch (e: Exception) {
                // Not installed, or it won't take the link: try the next.
            }
        }
        app.model.notice = "Couldn't open YouTube. Is the YouTube app installed on this TV?"
    }

    @Suppress("DEPRECATION")
    private fun hideBars() {
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_FULLSCREEN or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideBars()
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        app.updater.activity = this
        app.cameToFront()
        current?.onResume()
        app.updater.opened()
    }

    override fun onPause() {
        resumed = false
        current?.onPause()
        if (app.updater.activity === this) app.updater.activity = null
        app.leftFront()
        super.onPause()
    }

    override fun onDestroy() {
        gone = true
        current?.onHidden()
        current = null
        if (app.listener === onAppChange) app.listener = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST) app.link.permissionAnswered()
    }

    /** A key nothing took: hand it to the screen that is up, in case it had lost the remote. */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val v = current?.view
        if (v != null && keyCode != KeyEvent.KEYCODE_BACK && !v.hasFocus()) {
            v.requestFocus()
            if (v.onKeyDown(keyCode, event)) return true
        }
        return super.onKeyDown(keyCode, event)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (current?.onBack() == true) return
        if (app.model.route != Route.Menu) {
            app.model.route = Route.Menu
            return
        }
        @Suppress("DEPRECATION")
        super.onBackPressed()
    }

    private companion object {
        const val PERMISSION_REQUEST = 7
    }
}
