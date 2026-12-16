package com.lightwave.wait.update

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.widget.Toast
import com.lightwave.wait.MainActivity
import com.lightwave.wait.Prefs
import com.lightwave.wait.core.UpdateInfo
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Calendar
import java.util.concurrent.Executors

/**
 * Keeps the app current from its GitHub release. The release holds the APK and a small file that
 * says which build it is; when that build is newer than the one installed, the APK is downloaded,
 * checked against the release's fingerprint, and handed to Android to install over this app.
 *
 * Everything here runs on the main thread except the download itself.
 */
class Updater(private val app: Context, private val prefs: Prefs) {
    private enum class Phase { IDLE, CHECKING, DOWNLOADING, INSTALLING }

    var onChange: (() -> Unit)? = null
    /** False while something plays that an install must not cut off. */
    var canInterrupt: () -> Boolean = { true }
    /** The screen in front, for the questions only Android can ask. */
    var activity: Activity? = null

    var status: String = ""
        private set
    /** A build newer than this one, once a check has found it. */
    var found: UpdateInfo? = null
        private set

    val busy: Boolean get() = phase != Phase.IDLE

    var auto: Boolean
        get() = prefs.get(AUTO_KEY) != "off"
        set(value) {
            prefs.put(AUTO_KEY, if (value) null else "off")
            onChange?.invoke()
        }

    val installedCode: Long
    val installedName: String

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "updater").also { it.isDaemon = true } }
    private val dir = File(app.cacheDir, "update")
    private var phase = Phase.IDLE
    private var lastCheck = 0L
    private var held = false
    /** The build Android was last asked to install; it is not offered again by itself this run. */
    private var triedCode = 0
    /** After a download that failed, the earliest moment it is tried again without being asked. */
    private var retryAfter = 0L
    private var installCount = 0
    private var heldConfirm: Intent? = null

    init {
        val info = app.packageManager.getPackageInfo(app.packageName, 0)
        installedCode = longVersion(info)
        installedName = info.versionName ?: ""
        dir.listFiles()?.forEach { it.delete() }
    }

    private fun set(text: String) {
        status = text
        onChange?.invoke()
    }

    // When to look

    /** The app came to the front. */
    fun opened() {
        val confirm = heldConfirm
        if (confirm != null) {
            heldConfirm = null
            ask(confirm)
            return
        }
        val f = found
        if (f != null && auto && mayTry(f)) {
            install(f, attended = true)
        } else if (lastCheck == 0L || SystemClock.elapsedRealtime() - lastCheck > RECHECK_ON_OPEN_MS) {
            check(installAfter = auto, byHand = false)
        }
    }

    /** Called about once a minute while the app is in front. */
    fun tick() {
        if (phase != Phase.IDLE) return
        if (lastCheck != 0L && SystemClock.elapsedRealtime() - lastCheck > CHECK_EVERY_MS) {
            check(installAfter = false, byHand = false)
            return
        }
        // Nobody is watching in the small hours: install then, but only when this TV lets the
        // update go in without a question and lets the app come back by itself afterwards.
        val f = found ?: return
        if (!nightInstallOk(f)) return
        // The release may have moved on since it was last read: read it again first.
        if (SystemClock.elapsedRealtime() - lastCheck > RECHECK_ON_OPEN_MS) check(installAfter = true, byHand = false, attended = false)
        else install(f, attended = false)
    }

    /** True when [info] may go in with nobody there: at night, not over a video, and with no question. */
    private fun nightInstallOk(info: UpdateInfo): Boolean {
        if (!auto || !mayTry(info) || prefs.get(NEEDS_HAND_KEY) == info.versionCode.toString()) return false
        val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
        // Never over a video: a stream left on overnight is not cut off for an update.
        return hour in 3..4 && canInterrupt() && canInstallUnattended()
    }

    /** True when this build may be tried without anyone asking for it. */
    private fun mayTry(info: UpdateInfo): Boolean =
        info.versionCode != triedCode && SystemClock.elapsedRealtime() >= retryAfter

    fun checkNow() = check(installAfter = false, byHand = true)

    fun updateNow() {
        val f = found
        if (f == null) check(installAfter = true, byHand = true) else install(f, attended = true)
    }

    /** A video ended or was left: carry on with an install that waited for it. */
    fun screenFree() {
        val f = found
        if (held && f != null && phase == Phase.IDLE && canInterrupt()) install(f, attended = true)
    }

    /** True when Android lets this app come back to the front by itself after it is replaced. */
    fun canReopenItself(): Boolean = Build.VERSION.SDK_INT < 29 || Settings.canDrawOverlays(app)

    /** The settings screen where that is allowed, when this TV has one. */
    fun reopenSettings(): Intent? {
        if (Build.VERSION.SDK_INT < 29 || canReopenItself()) return null
        val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:" + app.packageName))
        return if (intent.resolveActivity(app.packageManager) != null) intent else null
    }

    private fun canInstallUnattended(): Boolean =
        Build.VERSION.SDK_INT >= 31 && app.packageManager.canRequestPackageInstalls() && canReopenItself()

    // Looking

    private class Checked(val info: UpdateInfo?, val problem: String?)

    private fun check(installAfter: Boolean, byHand: Boolean, attended: Boolean = true) {
        if (phase != Phase.IDLE) return
        phase = Phase.CHECKING
        if (byHand) set("Checking…")
        worker.execute {
            val result = try {
                val text = String(read(UpdateInfo.url(UpdateInfo.MANIFEST), 64 * 1024), Charsets.UTF_8)
                val info = UpdateInfo.parse(text)
                Checked(info, if (info == null) "the release's details couldn't be read" else null)
            } catch (e: Exception) {
                Checked(null, e.message ?: e.javaClass.simpleName)
            }
            main.post {
                phase = Phase.IDLE
                lastCheck = SystemClock.elapsedRealtime()
                val info = result.info
                when {
                    info == null -> if (byHand || found == null) set("Couldn't check for updates: ${result.problem}")
                    !info.isNewerThan(installedCode) -> {
                        found = null
                        set("Up to date")
                    }
                    else -> {
                        found = info
                        set("${label(info)} is available")
                        if (installAfter && !attended) {
                            if (nightInstallOk(info)) install(info, attended = false)
                        } else if (installAfter && (byHand || mayTry(info))) {
                            install(info, attended = true)
                        }
                    }
                }
            }
        }
    }

    private fun label(info: UpdateInfo) = "Version ${info.versionName} (${info.versionCode})"

    private fun open(address: String): HttpURLConnection {
        val conn = URL(address).openConnection() as HttpURLConnection
        conn.connectTimeout = 20_000
        conn.readTimeout = 30_000
        conn.useCaches = false
        conn.instanceFollowRedirects = true
        conn.setRequestProperty("Cache-Control", "no-cache")
        conn.setRequestProperty("User-Agent", "ParkPulseAndroidTV/$installedName")
        return conn
    }

    private fun read(address: String, limit: Int): ByteArray {
        val conn = open(address)
        try {
            val code = conn.responseCode
            if (code != 200) throw IllegalStateException("the release answered $code")
            val out = ByteArrayOutputStream()
            conn.inputStream.use { input ->
                val buf = ByteArray(8192)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    out.write(buf, 0, n)
                    if (out.size() > limit) throw IllegalStateException("the release's details are too long")
                }
            }
            return out.toByteArray()
        } finally {
            conn.disconnect()
        }
    }

    // Installing

    private fun install(info: UpdateInfo, attended: Boolean) {
        if (phase != Phase.IDLE) return
        if (attended && !canInterrupt()) {
            // Not in the middle of a show: it goes in when the video ends.
            held = true
            set("${label(info)} installs when the video ends")
            return
        }
        held = false
        phase = Phase.DOWNLOADING
        triedCode = info.versionCode
        installCount += 1
        val mine = installCount
        set("Downloading ${label(info).replaceFirstChar { it.lowercase() }}…")
        worker.execute {
            val problem = try {
                val file = download(info)
                val wrong = checkApk(file, info)
                if (wrong == null) commit(file, info, attended)
                wrong
            } catch (e: Exception) {
                e.message ?: e.javaClass.simpleName
            }
            main.post {
                if (problem != null) {
                    // Android was never asked, so this build may be tried again later by itself.
                    phase = Phase.IDLE
                    triedCode = 0
                    retryAfter = SystemClock.elapsedRealtime() + RETRY_AFTER_MS
                    set("Update didn't install: $problem")
                } else if (phase == Phase.DOWNLOADING && installCount == mine) {
                    phase = Phase.INSTALLING
                    set("Installing ${label(info).replaceFirstChar { it.lowercase() }}…")
                    // If Android never answers, don't stay busy for good.
                    main.postDelayed({
                        if (phase == Phase.INSTALLING && installCount == mine) {
                            phase = Phase.IDLE
                            set("Update didn't install: this TV gave no answer")
                        }
                    }, 10 * 60_000L)
                }
            }
        }
    }

    private fun download(info: UpdateInfo): File {
        if (info.size > MAX_APK_BYTES) throw IllegalStateException("the download is too large")
        dir.mkdirs()
        val file = File(dir, "ParkPulse-${info.versionCode}.apk")
        val conn = open(UpdateInfo.url(UpdateInfo.APK))
        try {
            val code = conn.responseCode
            if (code != 200) throw IllegalStateException("the release answered $code")
            var total = 0L
            conn.inputStream.use { input ->
                FileOutputStream(file).use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > info.size) throw IllegalStateException("the download doesn't match the release")
                        out.write(buf, 0, n)
                    }
                }
            }
        } finally {
            conn.disconnect()
        }
        // The release is replaced with each build; a file caught mid-change must not go in.
        if (file.length() != info.size || UpdateInfo.sha256(file) != info.sha256) {
            file.delete()
            throw IllegalStateException("the download doesn't match the release")
        }
        return file
    }

    /** Null when the file is this app, newer, and signed like it; otherwise why not. */
    @Suppress("DEPRECATION")
    private fun checkApk(file: File, info: UpdateInfo): String? {
        val pm = app.packageManager
        var flags = PackageManager.GET_SIGNATURES
        if (Build.VERSION.SDK_INT >= 28) flags = flags or PackageManager.GET_SIGNING_CERTIFICATES
        val theirs = pm.getPackageArchiveInfo(file.path, flags) ?: return "the download is not an app file"
        if (theirs.packageName != app.packageName) return "the download is a different app"
        if (longVersion(theirs) <= installedCode) return "the download is not newer than this app"
        if (longVersion(theirs) != info.versionCode.toLong()) return "the download doesn't match the release"
        val mine = pm.getPackageInfo(app.packageName, flags)
        val a = certs(theirs)
        val b = certs(mine)
        // Some Android versions don't report a file's signature here; Android itself still
        // refuses an update that isn't signed like the installed app.
        if (a.isNotEmpty() && b.isNotEmpty() && a != b) return "the download is signed with a different key"
        return null
    }

    @Suppress("DEPRECATION")
    private fun certs(info: PackageInfo): Set<String> {
        val out = HashSet<String>()
        if (Build.VERSION.SDK_INT >= 28) {
            val signing = info.signingInfo
            if (signing != null) {
                val list = if (signing.hasMultipleSigners()) signing.apkContentsSigners else signing.signingCertificateHistory
                list?.forEach { out.add(it.toCharsString()) }
            }
        }
        if (out.isEmpty()) info.signatures?.forEach { out.add(it.toCharsString()) }
        return out
    }

    private fun commit(file: File, info: UpdateInfo, attended: Boolean) {
        val installer = app.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(app.packageName)
        params.setSize(file.length())
        if (Build.VERSION.SDK_INT >= 31) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        val session = installer.openSession(id)
        try {
            session.openWrite("ParkPulse.apk", 0, file.length()).use { out ->
                FileInputStream(file).use { it.copyTo(out, 256 * 1024) }
                session.fsync(out)
            }
            val intent = Intent(app, InstallReceiver::class.java)
                .setAction(InstallReceiver.ACTION)
                .putExtra(InstallReceiver.EXTRA_ATTENDED, attended)
                .putExtra(InstallReceiver.EXTRA_CODE, info.versionCode)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= 31) flags = flags or PendingIntent.FLAG_MUTABLE
            val pending = PendingIntent.getBroadcast(app, id, intent, flags)
            // Remembered on disk first: the app is closed the moment the new build goes in, and
            // the new build reads this to know it should come back to the front.
            prefs.putNow(REOPEN_KEY, System.currentTimeMillis().toString())
            if (attended && Build.VERSION.SDK_INT >= 31 && !canReopenItself()) {
                // The update goes in without a question and this TV won't let the app come back by
                // itself: say so first, so the app closing doesn't look like a crash.
                main.post {
                    try {
                        Toast.makeText(app, "Park Pulse is updating and will close. Open it again in a moment.", Toast.LENGTH_LONG).show()
                    } catch (e: Exception) { }
                }
            }
            session.commit(pending.intentSender)
        } catch (e: Exception) {
            try { session.abandon() } catch (ignored: Exception) { }
            prefs.putNow(REOPEN_KEY, null)
            throw e
        } finally {
            try { session.close() } catch (ignored: Exception) { }
        }
    }

    /** Android's answer to an install, passed on by [InstallReceiver]. */
    fun installResult(result: Int, message: String?, confirm: Intent?, sessionId: Int, attended: Boolean, code: Int) {
        when (result) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                if (confirm == null) return
                if (!attended) {
                    // Nobody is there to answer; a question left on screen would cover the sign.
                    try { app.packageManager.packageInstaller.abandonSession(sessionId) } catch (e: Exception) { }
                    prefs.put(NEEDS_HAND_KEY, code.toString())
                    prefs.putNow(REOPEN_KEY, null)
                    phase = Phase.IDLE
                    // Android was asked but nothing went in: the next open may try this build again.
                    triedCode = 0
                    set("An update is ready. It installs the next time Park Pulse is opened")
                    return
                }
                set("This TV is asking whether to install the update")
                ask(confirm)
            }
            PackageInstaller.STATUS_SUCCESS -> {
                phase = Phase.IDLE
                set("Updated")
            }
            else -> {
                phase = Phase.IDLE
                prefs.putNow(REOPEN_KEY, null)
                val why = when (result) {
                    PackageInstaller.STATUS_FAILURE_ABORTED -> "it was cancelled"
                    PackageInstaller.STATUS_FAILURE_BLOCKED -> "this TV blocked it"
                    PackageInstaller.STATUS_FAILURE_CONFLICT -> "it conflicts with the app that is installed"
                    PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "it doesn't suit this TV"
                    PackageInstaller.STATUS_FAILURE_INVALID -> "this TV didn't accept the file"
                    PackageInstaller.STATUS_FAILURE_STORAGE -> "there isn't enough storage"
                    else -> message ?: "this TV refused it"
                }
                set("Update didn't install: $why")
            }
        }
    }

    private fun ask(confirm: Intent) {
        val a = activity
        if (a == null) {
            heldConfirm = confirm
            return
        }
        try {
            a.startActivity(confirm)
        } catch (e: Exception) {
            phase = Phase.IDLE
            set("Update didn't install: this TV couldn't show its install question")
        }
    }

    companion object {
        const val REOPEN_KEY = "update.reopen"
        private const val AUTO_KEY = "update.auto"
        private const val NEEDS_HAND_KEY = "update.needsHand"
        private const val CHECK_EVERY_MS = 6 * 3_600_000L
        private const val RECHECK_ON_OPEN_MS = 10 * 60_000L
        private const val RETRY_AFTER_MS = 30 * 60_000L
        private const val MAX_APK_BYTES = 300L * 1024 * 1024

        @Suppress("DEPRECATION")
        fun longVersion(info: PackageInfo): Long =
            if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

        /** Brings the app back to the front after it was replaced, where Android allows that. */
        fun reopen(context: Context) {
            try {
                context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (e: Exception) {
                // Not allowed on this TV; the app waits to be opened by hand.
            }
        }
    }
}
