package com.local.movfinder.browser

import android.webkit.JavascriptInterface

/**
 * Receives reports from sniffer.js. Equivalent of Browser's WKScriptMessageHandler conformance.
 * [onReport] always runs on a background thread per the Android WebView contract, so callers
 * must hop back to the main thread themselves.
 *
 * [page] is the address of the frame that found the video (often a player iframe), which
 * the video server usually expects as the Referer, as on iOS.
 */
class VideoFinderJsBridge(private val onReport: (url: String, hint: String, page: String?) -> Unit) {
    @JavascriptInterface
    fun report(url: String, hint: String, page: String?) {
        onReport(url, hint, page)
    }

    @JavascriptInterface
    fun report(url: String, hint: String) {
        onReport(url, hint, null)
    }
}
