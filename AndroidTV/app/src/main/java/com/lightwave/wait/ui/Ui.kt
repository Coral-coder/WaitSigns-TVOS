package com.lightwave.wait.ui

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.util.TypedValue
import android.view.Gravity
import android.widget.TextView

/** Small helpers for the screens built from ordinary views (menu and players). */
object Ui {
    /** Pixels per design unit: screens are laid out for 1920 x 1080 and scaled to the TV. */
    fun unit(context: Context): Float {
        val dm = context.resources.displayMetrics
        val w = maxOf(dm.widthPixels, dm.heightPixels)
        val h = minOf(dm.widthPixels, dm.heightPixels)
        return maxOf(0.25f, minOf(w / 1920f, h / 1080f))
    }

    fun text(context: Context, unit: Float, size: Float, color: Int, face: Typeface = Face.regular): TextView {
        val t = TextView(context)
        t.setTextSize(TypedValue.COMPLEX_UNIT_PX, size * unit)
        t.setTextColor(color)
        t.typeface = face
        t.includeFontPadding = false
        return t
    }

    fun box(fill: Int, radius: Float, strokeColor: Int = 0, strokeWidth: Float = 0f): GradientDrawable {
        val d = GradientDrawable()
        d.setColor(fill)
        d.cornerRadius = radius
        if (strokeWidth > 0f) d.setStroke(maxOf(1, Math.round(strokeWidth)), strokeColor)
        return d
    }

    /** A button's look: gold when the remote is on it, a quiet card otherwise. */
    fun buttonBackground(unit: Float, radius: Float = 22f): Drawable {
        val d = StateListDrawable()
        d.addState(intArrayOf(android.R.attr.state_focused), box(Tint.gold, radius * unit))
        d.addState(intArrayOf(android.R.attr.state_pressed), box(Tint.gold, radius * unit))
        d.addState(intArrayOf(android.R.attr.state_selected), box(Tint.card, radius * unit, Tint.gold, 3f * unit))
        d.addState(intArrayOf(-android.R.attr.state_enabled), box(Tint.a(Tint.card, 0.45), radius * unit))
        d.addState(intArrayOf(), box(Tint.a(Tint.card, 0.9), radius * unit, Tint.line, 2f * unit))
        return d
    }

    fun buttonTextColors(): ColorStateList = ColorStateList(
        arrayOf(
            intArrayOf(android.R.attr.state_focused),
            intArrayOf(android.R.attr.state_pressed),
            intArrayOf(-android.R.attr.state_enabled),
            intArrayOf(),
        ),
        intArrayOf(Tint.deep, Tint.deep, Tint.a(Tint.dim, 0.6), Tint.white),
    )

    /** A focusable, clickable line of text that looks like a button. */
    fun button(context: Context, unit: Float, label: CharSequence, size: Float = 30f, onClick: () -> Unit): TextView {
        val b = text(context, unit, size, Tint.white, Face.medium)
        b.text = label
        b.setTextColor(buttonTextColors())
        b.background = buttonBackground(unit)
        b.gravity = Gravity.CENTER_VERTICAL
        val h = Math.round(28f * unit)
        val v = Math.round(18f * unit)
        b.setPadding(h, v, h, v)
        b.isFocusable = true
        b.isFocusableInTouchMode = false
        b.isClickable = true
        b.setOnClickListener { onClick() }
        return b
    }

    /** "1:05" or "1:02:05". */
    fun clock(ms: Long): String {
        val total = maxOf(0L, ms / 1000)
        val h = total / 3600
        val m = total % 3600 / 60
        val s = total % 60
        return if (h > 0) String.format(java.util.Locale.US, "%d:%02d:%02d", h, m, s)
        else String.format(java.util.Locale.US, "%d:%02d", m, s)
    }
}
