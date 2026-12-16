package com.lightwave.wait.update

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import com.lightwave.wait.ParkPulseApp

/** Hears Android's answer to an update this app asked it to install. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION) return
        val result = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        @Suppress("DEPRECATION")
        val confirm: Intent? =
            if (result == PackageInstaller.STATUS_PENDING_USER_ACTION) intent.getParcelableExtra(Intent.EXTRA_INTENT) else null
        val session = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val attended = intent.getBooleanExtra(EXTRA_ATTENDED, true)
        val code = intent.getIntExtra(EXTRA_CODE, 0)
        val updater = (context.applicationContext as? ParkPulseApp)?.updaterIfStarted
        if (updater != null) {
            updater.installResult(result, message, confirm, session, attended, code)
        } else if (result == PackageInstaller.STATUS_PENDING_USER_ACTION && session >= 0) {
            // The app isn't running any more, so nobody could answer: drop the half-done install.
            try { context.packageManager.packageInstaller.abandonSession(session) } catch (e: Exception) { }
        }
    }

    companion object {
        const val ACTION = "com.lightwave.wait.UPDATE_RESULT"
        const val EXTRA_ATTENDED = "attended"
        const val EXTRA_CODE = "code"
    }
}
