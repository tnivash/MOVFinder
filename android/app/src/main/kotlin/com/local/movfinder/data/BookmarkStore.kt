package com.local.movfinder.data

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

private val BOOKMARKS_KEY = stringPreferencesKey("bookmarks")
private val json = Json { ignoreUnknownKeys = true }

/** Bookmarks stay on this device. Port of BookmarkStore (Bookmarks.swift), backed by DataStore. */
class BookmarkStore(private val dataStore: DataStore<Preferences>, private val scope: CoroutineScope) {
    val items: StateFlow<List<Bookmark>> = dataStore.data
        .map { decode(it[BOOKMARKS_KEY]) }
        .stateIn(scope, SharingStarted.Eagerly, emptyList())

    fun contains(page: String): Boolean = items.value.any { it.page == page }

    /** Adds the bookmark (newest first), or removes it if already saved. */
    fun toggle(bookmark: Bookmark) {
        scope.launch {
            dataStore.edit { prefs ->
                val current = decode(prefs[BOOKMARKS_KEY])
                val updated = if (current.any { it.page == bookmark.page }) {
                    current.filterNot { it.page == bookmark.page }
                } else {
                    listOf(bookmark) + current
                }
                prefs[BOOKMARKS_KEY] = json.encodeToString(updated)
            }
        }
    }

    fun remove(bookmark: Bookmark) {
        scope.launch {
            dataStore.edit { prefs ->
                val current = decode(prefs[BOOKMARKS_KEY])
                prefs[BOOKMARKS_KEY] = json.encodeToString(current.filterNot { it.page == bookmark.page })
            }
        }
    }

    private fun decode(raw: String?): List<Bookmark> =
        raw?.let { runCatching { json.decodeFromString<List<Bookmark>>(it) }.getOrNull() } ?: emptyList()
}
