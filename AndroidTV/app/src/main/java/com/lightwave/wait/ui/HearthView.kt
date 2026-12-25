package com.lightwave.wait.ui

import android.content.Context
import android.graphics.Canvas
import android.os.SystemClock
import android.view.View
import android.widget.FrameLayout
import com.lightwave.wait.core.YuleChoices
import com.lightwave.wait.fire.FireView

/**
 * Holds the yule log: the simulated fire, or on a TV whose graphics can't draw that, the painted one that
 * came before it. Everything is let go of while the log is out of sight.
 */
class HearthView(context: Context, private val choices: YuleChoices, private val fresh: Boolean) : FrameLayout(context) {
    private var fire: FireView? = null
    private var painted: Painted? = null
    private var share = -1f

    init {
        isFocusable = false
        visibility = View.GONE
    }

    /** Makes the fire ready while [on]; puts it away otherwise. */
    fun burn(on: Boolean) {
        if (on == (visibility == View.VISIBLE)) return
        if (on) {
            share = -1f
            visibility = View.VISIBLE
            if (cannot) paint() else FireView(context, fresh) { cannot = true; fire?.let { removeView(it) }; fire = null; if (visibility == View.VISIBLE) paint() }.also {
                it.half = choices.halfSpeed
                it.brand = choices.brand
                fire = it
                addView(it, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            }
        } else {
            removeAllViews()
            fire = null
            painted?.log?.burn(false)
            painted = null
            visibility = View.GONE
        }
    }

    private fun paint() {
        if (painted != null) return
        painted = Painted().also { addView(it, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)) }
        share = -1f
    }

    /** How much of it shows: 0 is ready but unseen, 1 fills the screen. */
    fun show(share: Float) {
        if (share == this.share) return
        this.share = share
        // A view at nothing at all is never drawn, and so would never be made ready.
        alpha = maxOf(0.004f, share)
        fire?.watched = share > 0f
        painted?.on = share > 0f
    }

    /** The switches in the menu have changed. */
    fun refresh() {
        fire?.half = choices.halfSpeed
        fire?.brand = choices.brand
    }

    /** Throws a log on. The painted log has no pile to throw it on. */
    fun toss(power: Double) { fire?.toss(power) }

    private inner class Painted : View(context) {
        val log = YuleLog(context.assets) { postInvalidate() }
        var on = false
            set(value) {
                field = value
                invalidate()
            }
        private val began = SystemClock.uptimeMillis()

        init { log.burn(true) }

        override fun onDraw(canvas: Canvas) {
            val u = minOf(width / 1920f, height / 1080f)
            canvas.scale(u, u)
            log.draw(canvas, width / u, height / u, (SystemClock.uptimeMillis() - began) / 1000.0)
            if (on) postInvalidateDelayed(YuleLog.FRAME_MS)
        }
    }

    private companion object {
        /** Set once this TV has shown it can't draw the simulated fire, so it isn't asked again. */
        var cannot = false
    }
}
