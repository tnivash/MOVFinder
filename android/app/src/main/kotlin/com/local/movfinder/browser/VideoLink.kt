package com.local.movfinder.browser

import java.net.URI

enum class VideoKind(val label: String) {
    MP4("MP4"), HLS("HLS"), MOV("MOV"), WEBM("WEBM"), MKV("MKV"), DASH("DASH"), OTHER("VIDEO");

    /** Formats Android's Media3 player can open. */
    val isPlayable: Boolean get() = this != WEBM && this != MKV && this != DASH
}

/** A possible video address found on a page. Direct port of VideoLink.swift. */
data class VideoLink(
    val url: URI,
    val kind: VideoKind,
    /** True when a <video> element on the page used this address. */
    val fromPlayer: Boolean,
    /** The page or frame that used this video. */
    val referer: URI? = null,
) {
    val id: String get() = url.toString()

    val fileName: String
        get() {
            val name = url.path?.substringAfterLast('/') ?: ""
            return name.ifEmpty { url.host ?: "video" }
        }

    val mimeType: String
        get() = if (kind == VideoKind.HLS) "application/x-mpegURL" else MediaType.infoForPath(url.path ?: "")?.mimeType ?: "video/mp4"

    /** Lower sorts first. */
    val rank: Int
        get() {
            val kindRank = when (kind) {
                VideoKind.HLS -> 0
                VideoKind.MP4 -> 1
                VideoKind.MOV -> 2
                VideoKind.OTHER -> 3
                VideoKind.WEBM, VideoKind.MKV, VideoKind.DASH -> 4
            }
            return (if (fromPlayer) 0 else 10) + kindRank
        }

    companion object {
        /**
         * Returns null for anything that is not a usable, ad-free video address.
         * [hint] is "player" (from a <video> tag), "media" (server said it is video) or "link".
         */
        fun make(string: String, hint: String): VideoLink? {
            val url = try {
                val uri = URI(string)
                if (uri.scheme == null) return null else uri
            } catch (e: Exception) {
                return null
            }
            val scheme = url.scheme?.lowercase()
            if (scheme != "http" && scheme != "https") return null
            if (AdBlocker.isAd(url.toString())) return null

            val ext = (url.path ?: "").substringAfterLast('.', "").lowercase()
            val kind = when (ext) {
                "mp4", "m4v" -> VideoKind.MP4
                "m3u8" -> VideoKind.HLS
                "mov" -> VideoKind.MOV
                "webm" -> VideoKind.WEBM
                "mkv" -> VideoKind.MKV
                "mpd" -> VideoKind.DASH
                // Stream fragments, not whole videos.
                "ts", "m4s" -> return null
                "jpg", "jpeg", "png", "gif", "webp", "svg", "js", "css", "html", "vtt", "srt" -> return null
                else -> when (hint) {
                    "hls" -> VideoKind.HLS
                    "player", "media" -> VideoKind.OTHER
                    else -> return null
                }
            }
            return VideoLink(url = url, kind = kind, fromPlayer = hint == "player")
        }
    }
}
