package com.lightwave.wait.ui

import android.content.Context
import android.graphics.Color
import android.view.KeyEvent
import android.view.View
import android.widget.FrameLayout
import com.lightwave.wait.core.AppModel
import com.lightwave.wait.core.Route

/** The yule log opened from the menu: any day of the year, up until it is left. */
class YuleLogView(context: Context, private val model: AppModel) : FrameLayout(context), RouteView {
    private val hearth = HearthView(context, model.yule, fresh = true)
    override val view: View get() = this

    init {
        setBackgroundColor(Color.BLACK)
        isFocusable = true
        isFocusableInTouchMode = true
        addView(hearth, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        setOnClickListener { model.route = Route.Menu }
    }

    override fun refresh() = hearth.refresh()

    override fun onResume() {
        hearth.burn(true)
        hearth.show(1f)
    }

    override fun onPause() = hearth.burn(false)

    override fun onHidden() = hearth.burn(false)

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> if (event.repeatCount == 0) hearth.toss(tossPower())
            KeyEvent.KEYCODE_MENU -> model.route = Route.Menu
            // Held here so no other button can put the log away by accident.
            KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> {}
            else -> return super.onKeyDown(keyCode, event)
        }
        return true
    }
}

/** A button has no swing to it, so each throw is a little different from the last. */
internal fun tossPower(): Double = 0.35 + 0.45 * Math.random()
