package com.local.movfinder.browser

enum class MediaKind { VIDEO, AUDIO, IMAGE }

/** Extension-to-MIME-type table, matching Models.swift's `MediaType`. */
object MediaType {
    private val table = mapOf(
        "mp4" to "video/mp4", "m4v" to "video/mp4", "mov" to "video/quicktime",
        "mkv" to "video/x-matroska", "webm" to "video/webm", "avi" to "video/x-msvideo",
        "ts" to "video/mp2t", "m3u8" to "application/x-mpegURL", "mpd" to "application/dash+xml",
        "mp3" to "audio/mpeg", "m4a" to "audio/mp4", "aac" to "audio/aac", "flac" to "audio/flac",
        "wav" to "audio/wav", "ogg" to "audio/ogg",
        "jpg" to "image/jpeg", "jpeg" to "image/jpeg", "png" to "image/png", "gif" to "image/gif",
        "webp" to "image/webp", "vtt" to "text/vtt", "srt" to "application/x-subrip",
    )

    data class Info(val mimeType: String, val kind: MediaKind)

    fun mimeTypeForExtension(extension: String): String? = table[extension.lowercase()]

    fun infoForPath(path: String): Info? {
        val ext = path.substringAfterLast('.', "")
        val mime = mimeTypeForExtension(ext) ?: return null
        if (mime.startsWith("text/") || mime == "application/x-subrip") return null
        return Info(mime, kindForMime(mime))
    }

    fun kindForMime(mime: String): MediaKind = when {
        mime.startsWith("audio/") -> MediaKind.AUDIO
        mime.startsWith("image/") -> MediaKind.IMAGE
        else -> MediaKind.VIDEO
    }
}
