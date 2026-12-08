package com.local.movfinder.data

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import com.local.movfinder.browser.WebsiteAddress
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.net.URI

/** One of the user's websites to look on. Port of SearchSite (SearchSettings.swift). */
@Serializable
data class SearchSite(val url: String, val isOn: Boolean = true) {
    val id: String get() = url

    val name: String
        get() {
            val uri = runCatching { URI(url) }.getOrNull()
            val host = uri?.host ?: url
            val path = uri?.path?.let { if (it == "/") "" else it } ?: ""
            val bareHost = if (host.startsWith("www.")) host.substring(4) else host
            return bareHost + path
        }
}

/** Where to search when only a video name is typed. Port of SearchScope. */
enum class SearchScope(val title: String) {
    SITES_FIRST("My websites, then everywhere"),
    SITES_ONLY("My websites only"),
    EVERYWHERE("Everywhere"),
}

private val SITES_KEY = stringPreferencesKey("searchSites")
private val SCOPE_KEY = stringPreferencesKey("searchScope")
private val json = Json { ignoreUnknownKeys = true }

/** The website list and scope, kept on this device. Port of SearchSettings.swift. */
class SearchSettingsStore(private val dataStore: DataStore<Preferences>, private val coroutineScope: CoroutineScope) {
    val sites: StateFlow<List<SearchSite>> = dataStore.data
        .map { decodeSites(it[SITES_KEY]) }
        .stateIn(coroutineScope, SharingStarted.Eagerly, emptyList())

    val scope: StateFlow<SearchScope> = dataStore.data
        .map { decodeScope(it[SCOPE_KEY]) }
        .stateIn(coroutineScope, SharingStarted.Eagerly, SearchScope.SITES_FIRST)

    /** The websites to search, in list order. */
    val activeSites: StateFlow<List<String>> = combine(sites, scope) { siteList, scopeValue ->
        if (scopeValue == SearchScope.EVERYWHERE) emptyList() else siteList.filter { it.isOn }.map { it.url }
    }.stateIn(coroutineScope, SharingStarted.Eagerly, emptyList())

    val searchesWholeWeb: StateFlow<Boolean> = scope
        .map { it != SearchScope.SITES_ONLY }
        .stateIn(coroutineScope, SharingStarted.Eagerly, true)

    val summary: StateFlow<String> = combine(activeSites, scope, searchesWholeWeb) { active, scopeValue, wholeWeb ->
        val count = active.size
        if (scopeValue == SearchScope.EVERYWHERE || (count == 0 && wholeWeb)) {
            "Searching everywhere"
        } else {
            val list = if (count == 1) "1 website" else "$count websites"
            if (wholeWeb) "Searching $list, then everywhere" else "Searching $list only"
        }
    }.stateIn(coroutineScope, SharingStarted.Eagerly, "Searching everywhere")

    /**
     * The persisted values, read straight from disk. The StateFlows above start from a default
     * and fill in asynchronously, so paths that run before the UI is live (a deep link on launch)
     * must ask for the stored values instead.
     */
    suspend fun persistedScope(): Pair<List<String>, Boolean> {
        val prefs = dataStore.data.first()
        val stored = decodeScope(prefs[SCOPE_KEY])
        val sites = if (stored == SearchScope.EVERYWHERE) {
            emptyList()
        } else {
            decodeSites(prefs[SITES_KEY]).filter { it.isOn }.map { it.url }
        }
        return sites to (stored != SearchScope.SITES_ONLY)
    }

    /** False when the text is not a website address. */
    fun add(text: String): Boolean {
        val url = WebsiteAddress.parse(text) ?: return false
        coroutineScope.launch {
            dataStore.edit { prefs ->
                val current = decodeSites(prefs[SITES_KEY]).toMutableList()
                val index = current.indexOfFirst { it.url == url.toString() }
                if (index >= 0) {
                    current[index] = current[index].copy(isOn = true)
                } else {
                    current.add(SearchSite(url.toString()))
                }
                prefs[SITES_KEY] = json.encodeToString(current)
            }
        }
        return true
    }

    fun setOn(isOn: Boolean, site: SearchSite) {
        coroutineScope.launch {
            dataStore.edit { prefs ->
                val current = decodeSites(prefs[SITES_KEY]).map { if (it.id == site.id) it.copy(isOn = isOn) else it }
                prefs[SITES_KEY] = json.encodeToString(current)
            }
        }
    }

    fun remove(site: SearchSite) {
        coroutineScope.launch {
            dataStore.edit { prefs ->
                val current = decodeSites(prefs[SITES_KEY]).filterNot { it.id == site.id }
                prefs[SITES_KEY] = json.encodeToString(current)
            }
        }
    }

    fun move(from: Int, to: Int) {
        coroutineScope.launch {
            dataStore.edit { prefs ->
                val current = decodeSites(prefs[SITES_KEY]).toMutableList()
                if (from !in current.indices) return@edit
                val item = current.removeAt(from)
                current.add(to.coerceIn(0, current.size), item)
                prefs[SITES_KEY] = json.encodeToString(current)
            }
        }
    }

    fun setScope(value: SearchScope) {
        coroutineScope.launch {
            dataStore.edit { prefs -> prefs[SCOPE_KEY] = value.name }
        }
    }

    private fun decodeSites(raw: String?): List<SearchSite> =
        raw?.let { runCatching { json.decodeFromString<List<SearchSite>>(it) }.getOrNull() } ?: emptyList()

    private fun decodeScope(raw: String?): SearchScope =
        raw?.let { runCatching { SearchScope.valueOf(it) }.getOrNull() } ?: SearchScope.SITES_FIRST
}
