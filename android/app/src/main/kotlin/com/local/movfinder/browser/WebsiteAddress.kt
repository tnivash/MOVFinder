package com.local.movfinder.browser

import java.net.URI

/** Turns typed text into a web address, or null when it is not one. Port of Browser.website(from:). */
object WebsiteAddress {
    fun parse(input: String): URI? {
        val text = input.trim()
        if (text.isEmpty() || text.contains(" ")) return null
        val lower = text.lowercase()
        if (lower.startsWith("http://") || lower.startsWith("https://")) {
            return try {
                URI(text)
            } catch (e: Exception) {
                null
            }
        }
        val url = try {
            URI("https://$text")
        } catch (e: Exception) {
            return null
        }
        val host = url.host ?: return null
        if (!host.contains('.') || host.endsWith(".")) return null
        return url
    }
}
