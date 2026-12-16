package com.lightwave.wait.core

import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Locale

/** What the release says about its newest build. Written by the build workflow next to the APK. */
data class UpdateInfo(val versionCode: Int, val versionName: String, val sha256: String, val size: Long) {
    fun isNewerThan(installedCode: Long): Boolean = versionCode > installedCode

    companion object {
        const val REPO = "Coral-coder/WaitSigns-TVOS"
        /** One release that every build replaces, so its address never changes. */
        const val TAG = "androidtv"
        const val APK = "ParkPulse-AndroidTV.apk"
        const val MANIFEST = "ParkPulse-AndroidTV.json"

        fun url(file: String): String = "https://github.com/$REPO/releases/download/$TAG/$file"

        /** Reads the release's small JSON file; null when anything in it looks wrong. */
        fun parse(text: String): UpdateInfo? = try {
            val o = JSONObject(text)
            val code = (o.opt("versionCode") as? Number)?.toInt()
            val name = o.opt("versionName") as? String
            val sha = (o.opt("sha256") as? String)?.lowercase(Locale.US)
            val size = (o.opt("size") as? Number)?.toLong()
            if (code == null || code <= 0 || name == null || sha == null || size == null || size <= 0 ||
                sha.length != 64 || !sha.all { it in "0123456789abcdef" }
            ) null else UpdateInfo(code, name, sha, size)
        } catch (e: Exception) {
            null
        }

        fun sha256(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            FileInputStream(file).use { input ->
                val buf = ByteArray(256 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    digest.update(buf, 0, n)
                }
            }
            return digest.digest().joinToString("") { String.format(Locale.US, "%02x", it) }
        }
    }
}
