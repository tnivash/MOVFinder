package com.local.movfinder.browser

import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import java.io.ByteArrayInputStream

/**
 * Navigation policy and ad blocking for the hidden finder WebView.
 * Port of Browser's WKNavigationDelegate conformance. Android's WebView has no declarative
 * content-rule list, so ad requests are dropped here at interception time instead.
 */
class BrowserWebViewClient(
    private val onPageStarted: (String?) -> Unit,
    private val onPageFinished: (String?) -> Unit,
    private val onMainFrameError: (String) -> Unit,
    private val isPageLoaded: () -> Boolean,
    /** A request for a video file, from any frame, with the frame that asked for it. */
    private val onMediaRequest: (url: String, frame: String?) -> Unit = { _, _ -> },
) : WebViewClient() {

    private val allowedSchemes = setOf("http", "https", "about", "blob", "data")
    private val mediaFile = Regex("\\.(mp4|m4v|mov|m3u8)$", RegexOption.IGNORE_CASE)

    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
        if (AdBlocker.isAd(request.url.toString())) {
            return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
        }
        // Sees the requests of every frame, so a player iframe's video is found even where
        // the sniffer cannot run inside it (WebViews without document-start scripts).
        val path = request.url.path
        if (path != null && mediaFile.containsMatchIn(path)) {
            onMediaRequest(request.url.toString(), request.requestHeaders?.get("Referer"))
        }
        return null
    }

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        val url = request.url
        val scheme = url.scheme?.lowercase()
        // Blocks jumps to the Play Store and other apps.
        if (scheme !in allowedSchemes) return true
        if (AdBlocker.isAd(url.toString())) return true
        // A finished page jumping to another site without a tap is an ad redirect.
        val currentHost = view.url?.let { Uri.parse(it).host }
        if (request.isForMainFrame && isPageLoaded() && !request.hasGesture() &&
            scheme!!.startsWith("http") && url.host != currentHost
        ) {
            return true
        }
        return false
    }

    override fun onPageStarted(view: WebView, url: String?, favicon: android.graphics.Bitmap?) {
        onPageStarted(url)
    }

    override fun onPageFinished(view: WebView, url: String?) {
        onPageFinished(url)
    }

    override fun onReceivedError(
        view: WebView,
        request: WebResourceRequest,
        error: android.webkit.WebResourceError,
    ) {
        if (request.isForMainFrame) onMainFrameError(error.description?.toString() ?: "Failed to load.")
    }

    override fun onReceivedHttpError(
        view: WebView,
        request: WebResourceRequest,
        errorResponse: android.webkit.WebResourceResponse,
    ) {
        if (request.isForMainFrame && errorResponse.statusCode >= 400) {
            onMainFrameError("The server returned ${errorResponse.statusCode}.")
        }
    }
}
