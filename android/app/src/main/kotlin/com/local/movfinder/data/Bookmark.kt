package com.local.movfinder.data

import kotlinx.serialization.Serializable

/**
 * A saved video. The page is kept instead of the video file's address, because those
 * addresses often expire; playing it again fetches a fresh one. Port of Bookmark (Bookmarks.swift).
 */
@Serializable
data class Bookmark(val name: String, val page: String) {
    val id: String get() = page
}
