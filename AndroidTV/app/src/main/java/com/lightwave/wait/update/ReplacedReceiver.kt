package com.lightwave.wait.update

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.lightwave.wait.Prefs

/**
 * Runs in the new build right after an update went in. When the update was this app's own doing
 * (not a build installed by hand), the sign is brought back to the front.
 */
class ReplacedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val prefs = Prefs(context)
        val asked = prefs.get(Updater.REOPEN_KEY)?.toLongOrNull() ?: return
        prefs.putNow(Updater.REOPEN_KEY, null)
        if (System.currentTimeMillis() - asked in 0..15 * 60_000L) Updater.reopen(context)
    }
}
