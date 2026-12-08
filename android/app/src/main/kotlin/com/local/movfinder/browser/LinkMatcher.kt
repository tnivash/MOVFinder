package com.local.movfinder.browser

import java.net.URI

/** Picks the links that best match the video the user asked for. Direct port of LinkMatcher.swift. */
object LinkMatcher {
    data class Link(val href: String, val text: String)

    /** Search engines, and services whose videos cannot be played from a direct link. */
    private val skipped = listOf(
        "duckduckgo.com", "bing.com", "google.com", "youtube.com", "youtu.be", "netflix.com",
        "primevideo.com", "disneyplus.com", "hotstar.com", "wikipedia.org", "imdb.com",
    )

    private val searchParamNames = setOf("q", "s", "search", "query", "k", "keyword", "search_query")
    private val wordSplit = Regex("[^A-Za-z0-9]+")

    fun words(text: String): List<String> =
        text.lowercase().split(wordSplit).filter { it.isNotEmpty() }

    /** Share of the wanted words found in [text], or null when it is not a match. */
    fun score(text: String, wanted: String): Double? {
        val query = words(wanted)
        if (query.isEmpty()) return null
        val found = words(text)
        var hits = 0
        for (word in query) {
            if (word.all { it.isDigit() }) {
                // Numbers must be exact: episode 2 is not episode 12.
                val target = word.toIntOrNull()
                if (found.none { it.toIntOrNull() == target }) return null
                hits++
            } else if (found.any { it == word || (word.length >= 3 && it.startsWith(word)) }) {
                hits++
            }
        }
        val fraction = hits.toDouble() / query.size
        return if (fraction >= 0.6) fraction else null
    }

    fun matches(text: String, wanted: String): Boolean = score(text, wanted) != null

    private data class Ranked(val url: URI, val score: Double, val length: Int, val order: Int)

    /**
     * Best first. With a [site], only its own links count, so adverts are never followed.
     * Without one, the order of the search results breaks ties.
     */
    fun ranked(links: List<Link>, wanted: String, site: URI?, current: URI?): List<URI> {
        val home = site?.host?.let { bare(it) }
        val currentKey = current?.let { withoutFragment(it) }
        val found = mutableListOf<Ranked>()

        for ((order, link) in links.withIndex()) {
            val raw = parseOrNull(link.href) ?: continue
            val url = unwrap(raw)
            val scheme = url.scheme?.lowercase()
            val host = url.host?.let { bare(it) }
            if (scheme?.startsWith("http") != true || host == null) continue
            if (AdBlocker.isAd(url.toString()) || isSearchPage(url)) continue
            if (withoutFragment(url) == currentKey) continue
            if (home != null) {
                if (!belongs(host, home)) continue
            } else {
                if (skipped.any { belongs(host, it) }) continue
            }
            val text = link.text + " " + (url.path.orEmpty())
            val score = score(text, wanted) ?: continue
            // On one site, a shorter title is the closer match.
            val length = if (home == null) 0 else words(text).toSet().size
            found.add(Ranked(url, score, length, order))
        }

        val seen = HashSet<String>()
        return found
            .sortedWith(
                compareByDescending<Ranked> { it.score }
                    .thenBy { it.length }
                    .thenBy { it.order }
            )
            .mapNotNull { if (seen.add(withoutFragment(it.url))) it.url else null }
    }

    private fun belongs(host: String, domain: String): Boolean =
        host == domain || host.endsWith(".$domain")

    private fun bare(host: String): String {
        val lower = host.lowercase()
        return if (lower.startsWith("www.")) lower.substring(4) else lower
    }

    private fun withoutFragment(url: URI): String = url.toString().substringBefore('#')

    private fun queryParamNames(url: URI): Set<String> {
        val query = url.query ?: return emptySet()
        return query.split('&').mapNotNull { it.substringBefore('=', it).ifEmpty { null } }.toSet()
    }

    private fun queryParam(url: URI, name: String): String? {
        val query = url.query ?: return null
        for (pair in query.split('&')) {
            val eq = pair.indexOf('=')
            val key = if (eq >= 0) pair.substring(0, eq) else pair
            if (key == name) return if (eq >= 0) pair.substring(eq + 1) else ""
        }
        return null
    }

    private fun isSearchPage(url: URI): Boolean {
        if (url.path?.lowercase()?.contains("search") == true) return true
        return queryParamNames(url).any { it in searchParamNames }
    }

    /** DuckDuckGo wraps each result in a redirect address. */
    private fun unwrap(url: URI): URI {
        if (url.host?.endsWith("duckduckgo.com") != true || url.path !in listOf("/l", "/l/")) return url
        val target = queryParam(url, "uddg") ?: return url
        return parseOrNull(java.net.URLDecoder.decode(target, "UTF-8")) ?: url
    }

    private fun parseOrNull(text: String): URI? = try {
        val uri = URI(text)
        if (uri.scheme == null) null else uri
    } catch (e: Exception) {
        null
    }
}
