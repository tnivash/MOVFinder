package com.local.movfinder.browser

import java.net.URI

/**
 * Ad-domain blocklist, ported from AdBlocker.swift. Android's WebView has no declarative
 * content-rule API like WKContentRuleList, so blocking happens at request-interception time
 * (see BrowserWebViewClient.shouldInterceptRequest) plus CSS injected by [cssHideScript].
 */
object AdBlocker {
    val domains = listOf(
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com", "imasdk.googleapis.com",
        "amazon-adsystem.com", "adnxs.com", "adsrvr.org", "adform.net", "rubiconproject.com",
        "pubmatic.com", "openx.net", "criteo.com", "criteo.net", "casalemedia.com", "smartadserver.com",
        "taboola.com", "outbrain.com", "mgid.com", "revcontent.com", "popads.net", "popcash.net",
        "propellerads.com", "propellerclick.com", "onclickads.net", "adsterra.com", "exoclick.com",
        "exosrv.com", "magsrv.com", "juicyads.com", "trafficjunky.net", "trafficstars.com",
        "hilltopads.net", "clickadu.com", "adcash.com", "a-ads.com", "yandexadexchange.net",
        "moatads.com", "scorecardresearch.com", "quantserve.com", "hotjar.com", "teads.tv",
        "spotxchange.com", "springserve.com", "innovid.com", "serving-sys.com", "2mdn.net",
    )

    fun hostOf(url: String): String? = try {
        URI(url).host?.lowercase()
    } catch (e: Exception) {
        null
    }

    fun isAd(url: String): Boolean {
        val host = hostOf(url) ?: return false
        return domains.any { host == it || host.endsWith(".$it") }
    }

    /** Injected once per page to hide common ad containers (the CSS-display-none part of the iOS rule list). */
    val cssHideScript: String = """
        (function () {
            var style = document.createElement('style');
            style.textContent = "ins.adsbygoogle, [id^='google_ads'], [id^='div-gpt-ad'], .ad-banner, " +
                ".ad-container, .adsbox, .advertisement, iframe[src*='doubleclick'] { display: none !important; }";
            document.documentElement.appendChild(style);
        })();
    """.trimIndent()
}
