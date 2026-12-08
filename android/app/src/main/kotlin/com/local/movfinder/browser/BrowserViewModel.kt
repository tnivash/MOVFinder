package com.local.movfinder.browser

import android.annotation.SuppressLint
import android.app.Application
import android.webkit.CookieManager
import android.webkit.WebView
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import com.local.movfinder.R
import com.local.movfinder.data.Bookmark
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.net.URI

/**
 * Drives a web page the user never sees, and reports the video found on it.
 * Port of Browser.swift: a hidden [WebView] finds and ranks candidate videos, Media3's
 * ExoPlayer probes whether they really play (see [probeCandidate]).
 */
class BrowserViewModel(application: Application) : AndroidViewModel(application) {

    private val _state = MutableStateFlow(BrowserUiState())
    val state: StateFlow<BrowserUiState> = _state

    /** The user's websites, searched when no website is typed. Set by the UI before [go]. */
    var searchSites: List<String> = emptyList()
    var searchesWholeWeb: Boolean = true

    // Holds the application context, not an activity, so there is nothing to leak. JavaScript
    // is the whole point: the page has to run for its player to reveal the video address.
    @SuppressLint("StaticFieldLeak", "SetJavaScriptEnabled")
    val webView: WebView = WebView(application).apply {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        settings.javaScriptCanOpenWindowsAutomatically = false
        settings.setSupportMultipleWindows(false)
        settings.cacheMode = android.webkit.WebSettings.LOAD_NO_CACHE
        CookieManager.getInstance().setAcceptCookie(true)
        // Embedded players live in iframes from other sites and often need their own cookies.
        // WebView blocks those by default; WKWebView (iOS) does not.
        CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
        addJavascriptInterface(
            VideoFinderJsBridge { url, hint, page ->
                viewModelScope.launch(Dispatchers.Main) { onReport(url, hint, page) }
            },
            "AndroidVideoFinder",
        )
        webViewClient = BrowserWebViewClient(
            onPageStarted = { pageLoaded = false; pageError = null; videos.clear(); inject() },
            onPageFinished = { pageLoaded = true; inject() },
            onMainFrameError = { message -> pageError = message; pageLoaded = true },
            isPageLoaded = { pageLoaded },
            onMediaRequest = { url, frame ->
                viewModelScope.launch(Dispatchers.Main) { onReport(url, "link", frame) }
            },
        )
    }

    internal var pageLoaded = false
    internal var pageError: String? = null
    internal val videos = mutableListOf<VideoLink>()
    private val candidates = LinkedHashMap<String, Candidate>()
    private val failed = mutableSetOf<String>()
    private val probed = mutableSetOf<String>()
    private val probingJobs = mutableMapOf<String, Job>()
    private var savedName: Bookmark? = null
    private var searchJob: Job? = null
    private var injectJob: Job? = null
    private val probeSlots = Semaphore(3)

    /** Seconds to wait for a video on one page before trying the next. */
    private val patienceMs = 15_000L

    private val snifferScript: String by lazy {
        getApplication<Application>().resources.openRawResource(R.raw.sniffer)
            .bufferedReader().use { it.readText() }
    }

    init {
        // Like the iOS WKUserScript (atDocumentStart, forMainFrameOnly: false): runs before the
        // page's own scripts, in every frame. evaluateJavascript alone only reaches the top
        // frame, and most video players sit in an iframe, so their videos were never found.
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            runCatching { WebViewCompat.addDocumentStartJavaScript(webView, snifferScript, setOf("*")) }
        }
    }

    private fun inject() {
        webView.evaluateJavascript(snifferScript, null)
        webView.evaluateJavascript(AdBlocker.cssHideScript, null)
    }

    private fun onReport(url: String, hint: String, page: String?) {
        val link = VideoLink.make(url, hint) ?: return
        // The frame that used the video is the Referer its server expects, as on iOS.
        val frame = page?.takeIf { it.startsWith("http") }?.let { runCatching { URI(it) }.getOrNull() }
        val referer = frame ?: webView.url?.let { runCatching { URI(it) }.getOrNull() }
        add(link.copy(referer = referer))
    }

    internal fun updateState(transform: (BrowserUiState) -> BrowserUiState) {
        _state.update(transform)
    }

    /** One call does everything: search, find, play. */
    fun go() {
        var name = state.value.wanted.trim()
        var typed = state.value.address.trim()
        val lower = name.lowercase()
        if (typed.isEmpty() && listOf("http://", "https://", "www.").any { lower.startsWith(it) }) {
            typed = name
            name = ""
        }
        val site = WebsiteAddress.parse(typed)
        if (site == null && typed.isNotEmpty()) name = "$name $typed".trim()
        if (site == null && name.isEmpty()) return

        reset()
        videos.clear()
        updateState { it.copy(lastPlayed = null, source = null) }
        webView.stopLoading()

        if (site != null) {
            val direct = VideoLink.make(site.toString(), "link")
            if (direct != null) {
                add(direct)
                probeNewVideos()
                updateState { it.copy(source = Bookmark(if (name.isEmpty()) direct.fileName else name, site.toString())) }
                play(direct)
                return
            }
        }

        updateState { it.copy(phase = BrowserPhase.FINDING, status = "Searching…") }
        searchJob?.cancel()
        searchJob = viewModelScope.launch {
            if (name.isEmpty()) {
                if (site != null && playFirst(listOf(site), name)) return@launch
            } else if (site != null) {
                val pages = findPages(name, site)
                if (playFirst(pages, name)) return@launch
            } else {
                for (mine in searchSites) {
                    val uri = runCatching { URI(mine) }.getOrNull() ?: continue
                    val pages = findPages(name, uri)
                    if (playFirst(pages, name)) return@launch
                }
                if (searchesWholeWeb) {
                    val pages = searchWeb(name)
                    if (playFirst(pages, name)) return@launch
                }
            }
            val message = when {
                name.isEmpty() -> pageError ?: "No playable video on that page."
                site == null && searchSites.isEmpty() && !searchesWholeWeb ->
                    "No websites are switched on. Add one in Search settings."
                else -> "Could not find a playable video for “$name”." +
                    if (site == null && !searchesWholeWeb) " Only your websites were searched." else ""
            }
            updateState { it.copy(status = message, phase = BrowserPhase.FAILED) }
            webView.loadUrl("about:blank")
        }
    }

    /**
     * Opens each page in turn and plays the first HD video. A low quality one is
     * kept while two more pages are checked for something sharper.
     */
    private suspend fun playFirst(pages: List<URI>, name: String): Boolean {
        data class Spare(val candidate: Candidate, val source: Bookmark, val videos: List<VideoLink>, val all: Map<String, Candidate>)
        var spare: Spare? = null
        var checkedSinceSpare = 0
        for ((index, page) in pages.withIndex()) {
            if (spare != null) {
                checkedSinceSpare++
                if (checkedSinceSpare > 2) break
                updateState { it.copy(status = "Looking for better quality…") }
            } else {
                updateState {
                    it.copy(status = if (pages.size > 1) "Checking result ${index + 1} of ${pages.size}…" else "Getting the video…")
                }
            }
            forgetVideos()
            startLoading(page)
            val found = waitForVideo() ?: continue

            val title = listOf(name, webView.title ?: "", page.host ?: "").firstOrNull { it.isNotEmpty() }
            val origin = if (savedName?.page == page.toString()) savedName!! else Bookmark(title ?: found.link.fileName, page.toString())
            if (!found.isLowQuality) {
                updateState { it.copy(source = origin) }
                play(found.link)
                return true
            }
            if (found.height > (spare?.candidate?.height ?: 0.0)) {
                spare = Spare(found, origin, videos.toList(), candidates.toMap())
            }
        }
        val finalSpare = spare ?: return false
        forgetVideos()
        videos.addAll(finalSpare.videos)
        candidates.putAll(finalSpare.all)
        updateState { it.copy(source = finalSpare.source) }
        play(finalSpare.candidate.link)
        return true
    }

    fun home() {
        reset()
        webView.stopLoading()
        webView.loadUrl("about:blank")
        videos.clear()
        clearBrowsingData()
        updateState {
            it.copy(
                phase = BrowserPhase.IDLE, lastPlayed = null, source = null,
                wanted = "", address = "", playableVideos = emptyList(),
            )
        }
    }

    fun setWanted(value: String) = updateState { it.copy(wanted = value) }
    fun setAddress(value: String) = updateState { it.copy(address = value) }
    /** "Change search" keeps what was typed, so it can be changed. */
    fun backToStart() = updateState { it.copy(phase = BrowserPhase.IDLE) }
    fun dismissPlayer() = updateState { it.copy(playing = null) }

    fun play(bookmark: Bookmark) {
        updateState { it.copy(wanted = "", address = bookmark.page) }
        go()
        // Keep the saved name, also if the page is bookmarked again.
        savedName = bookmark
        if (state.value.source != null) updateState { it.copy(source = bookmark) }
    }

    fun play(link: VideoLink) {
        notePlaying(link)
        pauseHiddenMedia()
    }

    private fun notePlaying(link: VideoLink) {
        updateState { it.copy(lastPlayed = link, phase = BrowserPhase.READY, playing = link) }
    }

    /** The server refused a video: move on to the next best one. */
    fun playbackFailed(link: VideoLink) {
        failed.add(link.id)
        refreshPlayableVideos()
        Candidate.best(usableCandidates())?.let { play(it.link) }
    }

    private fun reset() {
        searchJob?.cancel()
        forgetVideos()
        failed.clear()
        pageError = null
        updateState { it.copy(playing = null) }
    }

    private fun forgetVideos() {
        probingJobs.values.forEach { it.cancel() }
        probingJobs.clear()
        candidates.clear()
        probed.clear()
        videos.clear()
        refreshPlayableVideos()
    }

    private fun usableCandidates(): List<Candidate> =
        videos.mapNotNull { if (it.id in failed) null else candidates[it.id] }

    private fun refreshPlayableVideos() {
        updateState { it.copy(playableVideos = Candidate.worthShowing(candidates.values.filter { c -> c.id !in failed })) }
    }

    internal fun startLoading(url: URI) {
        pageLoaded = false
        pageError = null
        webView.loadUrl(url.toString())
        // WebView has no document-start user script like WKUserScript, so the sniffer is
        // injected again over the first seconds until one of the attempts lands on the new
        // document. Re-injection is harmless: sniffer.js installs itself only once.
        injectJob?.cancel()
        injectJob = viewModelScope.launch {
            for (wait in listOf(300L, 500L, 700L, 1_500L, 2_000L)) {
                delay(wait)
                inject()
            }
        }
    }

    /** Watches the links the page reveals and returns the best playable one. */
    private suspend fun waitForVideo(): Candidate? {
        val start = System.currentTimeMillis()
        var firstFound: Long? = null
        while (true) {
            delay(300)
            probeNewVideos()
            val best = Candidate.best(usableCandidates())
            if (best != null) {
                val found = firstFound ?: System.currentTimeMillis()
                firstFound = found
                val waited = System.currentTimeMillis() - found
                val testing = probingJobs.size > probed.size
                val needed = if (best.isLong) 2_000 else 8_000
                if (waited >= needed && (!testing || waited >= 8_000)) return best
            } else if (pageError != null || System.currentTimeMillis() - start >= patienceMs) {
                return null
            }
        }
    }

    private fun probeNewVideos() {
        // The likeliest links come first; twenty tests per page are plenty.
        for (link in videos) {
            if (!link.kind.isPlayable || probingJobs.containsKey(link.id) || probingJobs.size >= 20) continue
            probingJobs[link.id] = viewModelScope.launch {
                val headers = headersFor(link)
                // Each test opens a real player with a hardware decoder, and phones only have a
                // handful: twenty at once made good videos fail to open and be thrown away.
                val result = probeSlots.withPermit { probeCandidate(getApplication(), link, headers) }
                if (result != null) candidates[link.id] = result else candidates.remove(link.id)
                probed.add(link.id)
                refreshPlayableVideos()
            }
        }
    }

    /** Sends the same cookies, browser name and referring page the website would. */
    suspend fun headersFor(link: VideoLink): Map<String, String> = withContext(Dispatchers.Main) {
        val headers = mutableMapOf<String, String>()
        headers["User-Agent"] = webView.settings.userAgentString
        CookieManager.getInstance().getCookie(link.url.toString())?.takeIf { it.isNotEmpty() }?.let {
            headers["Cookie"] = it
        }
        link.referer?.let { headers["Referer"] = it.toString() }
        headers
    }

    /** The copies of this video a TV could try, with their qualities. */
    fun castSources(link: VideoLink): List<com.local.movfinder.cast.CastSource> {
        val found = candidates.values.filter { it.id !in failed }
        return com.local.movfinder.cast.CastSource.ordered(link, found).map { copy ->
            com.local.movfinder.cast.CastSource(copy, isLive = candidates[copy.id]?.duration == Double.POSITIVE_INFINITY)
        }
    }

    fun add(link: VideoLink) {
        val index = videos.indexOfFirst { it.url == link.url }
        if (index >= 0) {
            if (!(link.fromPlayer && !videos[index].fromPlayer)) return
            videos[index] = videos[index].copy(fromPlayer = true)
        } else {
            if (videos.size >= 100) return
            videos.add(link)
        }
        videos.sortBy { it.rank }
    }

    /** Pauses the hidden page's own video once our own player is about to show. */
    private fun pauseHiddenMedia() {
        webView.evaluateJavascript(
            "document.querySelectorAll('video,audio').forEach(function(m){try{m.pause();}catch(e){}});",
            null,
        )
    }

    /**
     * iOS uses a non-persistent WKWebsiteDataStore, so nothing survives the app. Android's
     * WebView cookie jar and cache are process-wide and persistent, so the nearest equivalent
     * is to wipe them whenever the search is finished with.
     */
    private fun clearBrowsingData() {
        CookieManager.getInstance().removeAllCookies(null)
        CookieManager.getInstance().flush()
        webView.clearCache(true)
        webView.clearHistory()
    }

    override fun onCleared() {
        clearBrowsingData()
        webView.destroy()
        super.onCleared()
    }
}
