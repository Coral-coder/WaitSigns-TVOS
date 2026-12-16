package com.lightwave.wait.core

import java.io.File
import java.util.Locale

/** Photos and show files sent from the phone, kept in the app's own storage on the TV. */
class MediaStore(root: File, private val canShowPhoto: (File) -> Boolean = { true }) {
    val photosDir = File(root, "Photos")
    val showsDir = File(root, "Shows")
    val incomingDir = File(root, "Incoming")

    @Volatile var photos: List<String> = emptyList()
        private set

    init {
        for (dir in listOf(photosDir, showsDir, incomingDir)) dir.mkdirs()
        reloadPhotos()
    }

    fun reloadPhotos() {
        val names = photosDir.list() ?: emptyArray()
        photos = names.filter { extension(it) in PHOTO_EXTENSIONS }.sorted()
    }

    fun photoFile(name: String): File = File(photosDir, name)

    fun showFile(name: String): File = File(showsDir, name)

    /** Uploads that never finished (the app was closed mid-transfer). */
    fun cleanIncoming() {
        incomingDir.listFiles()?.forEach { it.delete() }
    }

    /** Moves an uploaded file into the photos folder under a safe, unique name. */
    fun addPhoto(temp: File, originalName: String): String? {
        val ext = extension(originalName)
        if (ext !in PHOTO_EXTENSIONS || !canShowPhoto(temp)) {
            temp.delete()
            return null
        }
        val stem = safeStem(originalName)
        var name = "$stem.$ext"
        var n = 2
        while (File(photosDir, name).exists()) {
            name = "$stem-$n.$ext"
            n += 1
        }
        if (!move(temp, File(photosDir, name))) {
            temp.delete()
            return null
        }
        reloadPhotos()
        return name
    }

    fun deletePhoto(name: String) {
        if (name !in photos) return
        photoFile(name).delete()
        reloadPhotos()
    }

    /** Moves an uploaded show file into place as `<show id>.<ext>`, replacing the old one. */
    fun placeShowFile(temp: File, showId: String, ext: String, replacing: String?): String? {
        val name = "$showId.$ext"
        val dest = File(showsDir, name)
        if (replacing != null && isPlainName(replacing)) File(showsDir, replacing).delete()
        dest.delete()
        if (!move(temp, dest)) {
            temp.delete()
            return null
        }
        return name
    }

    fun deleteShowFiles(show: ShowItem) {
        for (name in listOfNotNull(show.videoFile, show.cueFile)) {
            if (isPlainName(name)) File(showsDir, name).delete()
        }
    }

    fun fileExists(name: String?): Boolean =
        name != null && isPlainName(name) && File(showsDir, name).isFile

    /** Free space left for uploads, in bytes, or null when the system won't say. */
    fun freeSpace(): Long? {
        val free = showsDir.usableSpace
        return if (free > 0) free else null
    }

    private fun move(from: File, to: File): Boolean {
        if (from.renameTo(to)) return true
        return try {
            from.copyTo(to, overwrite = true)
            from.delete()
            true
        } catch (e: Exception) {
            to.delete()
            false
        }
    }

    companion object {
        val PHOTO_EXTENSIONS = setOf("jpg", "jpeg", "png", "heic", "heif")
        val VIDEO_EXTENSIONS = setOf("mp4", "mov", "m4v")

        fun extension(name: String): String {
            val base = name.substringAfterLast('/')
            val dot = base.lastIndexOf('.')
            return if (dot <= 0) "" else base.substring(dot + 1).lowercase(Locale.US)
        }

        /** A file name with no folder parts in it. */
        fun isPlainName(name: String): Boolean =
            name.isNotEmpty() && !name.contains('/') && !name.contains('\\') && name != "." && name != ".."

        fun safeStem(name: String): String {
            val base = name.substringAfterLast('/')
            val dot = base.lastIndexOf('.')
            val stem = if (dot <= 0) base else base.substring(0, dot)
            val cleaned = stem.filter { it.isLetterOrDigit() || it == '-' || it == '_' || it == ' ' }.trim()
            return if (cleaned.isEmpty()) "photo" else cleaned.take(60)
        }
    }
}
