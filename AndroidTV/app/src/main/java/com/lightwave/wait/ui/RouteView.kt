package com.lightwave.wait.ui

import android.view.View

/** One full-screen part of the app (the sign, the menu, a player). */
interface RouteView {
    val view: View
    /** Something the screen shows has changed. */
    fun refresh() {}
    fun onShown() {}
    fun onHidden() {}
    fun onResume() {}
    fun onPause() {}
    /** True when the screen dealt with Back itself. */
    fun onBack(): Boolean = false
}
