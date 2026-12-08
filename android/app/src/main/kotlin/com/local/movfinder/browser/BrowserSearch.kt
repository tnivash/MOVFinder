package com.local.movfinder.browser

import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONArray
import java.net.URI
import java.net.URLEncoder
import kotlin.coroutines.resume

/** Finding the pages that probably hold the video the user named. Port of Browser+Search.swift. */

private val RESULTS_SCRIPT = """
    (function () {
        return JSON.stringify(Array.from(document.querySelectorAll('a[href]'), function (a) {
            var parts = [a.innerText, a.title, a.getAttribute('aria-label')];
            a.querySelectorAll('img[alt]').forEach(function (i) { parts.push(i.alt); });
            return [String(a.href), parts.filter(Boolean).join(' ')];
        }));
    })();
""".trimIndent()

/** On one website: the page itself, then its search box, then a web search limited to it. */
suspend fun BrowserViewModel.findPages(wanted: String, start: URI): List<URI> {
    updateState { it.copy(status = "Opening the website…") }
    load(start)
    // The site may have redirected, for example to another domain name.
    val site = webView.url?.let { runCatching { URI(it) }.getOrNull() } ?: start
    // The address given may already be the video's own page.
    val own = if (LinkMatcher.matches(webView.title ?: "", wanted)) listOf(site) else emptyList()

    updateState { it.copy(status = "Looking for “$wanted”…") }
    var found = results(wanted, site)

    if (found.isEmpty() && own.isEmpty() && submitSiteSearch(wanted)) {
        updateState { it.copy(status = "Searching the website…") }
        found = results(wanted, site)
    }
    val host = site.host ?: ""
    if (found.isEmpty() && own.isEmpty() && host.any { it.isLetter() }) {
        updateState { it.copy(status = "Searching the web…") }
        load(searchAddress("site:$host $wanted"))
        found = results(wanted, site)
    }
    return own + found.take(3)
}

/** Without a website: the best web search results. */
suspend fun BrowserViewModel.searchWeb(wanted: String): List<URI> {
    updateState { it.copy(status = "Searching the web…") }
    load(searchAddress("$wanted video"))
    return results(wanted, null).take(6)
}

private fun searchAddress(query: String): URI =
    URI("https://html.duckduckgo.com/html/?q=" + URLEncoder.encode(query, "UTF-8"))

/** Loads a page and waits (at most 10 seconds) for it to finish. */
private suspend fun BrowserViewModel.load(url: URI) {
    startLoading(url)
    waitForPage()
}

private suspend fun BrowserViewModel.waitForPage() {
    var waited = 0
    while (waited < 10_000 && !pageLoaded) {
        delay(100)
        waited += 100
    }
}

/** Tries for a few seconds, because many sites fill in their lists late. */
private suspend fun BrowserViewModel.results(wanted: String, site: URI?): List<URI> {
    repeat(5) {
        val links = parseLinks(evalJs(RESULTS_SCRIPT))
        val current = webView.url?.let { runCatching { URI(it) }.getOrNull() }
        val found = LinkMatcher.ranked(links, wanted, site, current)
        if (found.isNotEmpty()) return found
        delay(800)
    }
    return emptyList()
}

private fun parseLinks(raw: String?): List<LinkMatcher.Link> {
    val text = decodeJsString(raw) ?: return emptyList()
    return try {
        val array = JSONArray(text)
        buildList {
            for (i in 0 until array.length()) {
                val pair = array.getJSONArray(i)
                add(LinkMatcher.Link(pair.getString(0), pair.optString(1, "")))
            }
        }
    } catch (e: Exception) {
        emptyList()
    }
}

private suspend fun BrowserViewModel.submitSiteSearch(wanted: String): Boolean {
    val escaped = wanted.replace("\\", "\\\\").replace("'", "\\'")
    val script = """
        (function () {
            var input = document.querySelector(['search', 'q', 's', 'query', 'keyword', 'k', 'search_query']
                .map(function (n) { return 'form input[name="' + n + '"]'; })
                .concat('form input[type="search"]').join(','));
            if (!input || !input.form) return false;
            input.value = '$escaped';
            setTimeout(function () {
                if (input.form.requestSubmit) input.form.requestSubmit(); else input.form.submit();
            }, 50);
            return true;
        })();
    """.trimIndent()
    pageLoaded = false
    val sent = evalJs(script) == "true"
    if (!sent) return false
    waitForPage()
    return true
}

private suspend fun BrowserViewModel.evalJs(script: String): String? = suspendCancellableCoroutine { cont ->
    webView.post {
        webView.evaluateJavascript(script) { result -> if (cont.isActive) cont.resume(result) }
    }
}

/** evaluateJavascript's callback gives a JSON-encoded result; a string result is quoted. */
private fun decodeJsString(raw: String?): String? {
    if (raw.isNullOrEmpty() || raw == "null") return null
    return try {
        org.json.JSONTokener(raw).nextValue() as? String
    } catch (e: Exception) {
        null
    }
}
