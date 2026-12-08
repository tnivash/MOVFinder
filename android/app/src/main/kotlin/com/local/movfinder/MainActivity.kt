package com.local.movfinder

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.ViewGroup
import androidx.fragment.app.FragmentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.unit.dp
import com.local.movfinder.browser.BrowserViewModel
import com.local.movfinder.cast.CastViewModel
import com.local.movfinder.data.AppDataViewModel
import com.local.movfinder.ui.screens.BookmarksScreen
import com.local.movfinder.ui.screens.CastPickerScreen
import com.local.movfinder.ui.screens.HomeScreen
import com.local.movfinder.ui.screens.PlayerScreen
import com.local.movfinder.ui.screens.SearchSettingsScreen
import com.local.movfinder.ui.screens.VideoListScreen
import com.local.movfinder.ui.theme.MovFinderTheme

private enum class Overlay { NONE, SETTINGS, BOOKMARKS, VIDEOS, TVS }

/** A FragmentActivity because the Cast button shows its device dialog as a fragment. */
class MainActivity : FragmentActivity() {
    private val browser: BrowserViewModel by viewModels()
    private val cast: CastViewModel by viewModels()
    private val appData: AppDataViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleDeepLink(intent)
        setContent {
            MovFinderTheme {
                MovFinderApp(browser, appData, cast)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleDeepLink(intent)
    }

    /** videofinder://open?video=name&url=https://... for Shortcuts/Tasker-style launches. */
    private fun handleDeepLink(intent: Intent?) {
        val data: Uri = intent?.data ?: return
        if (data.scheme != "videofinder" || data.host != "open") return
        val video = data.getQueryParameter("video").orEmpty()
        val url = data.getQueryParameter("url").orEmpty()
        if (video.isEmpty() && url.isEmpty()) return
        lifecycleScope.launch {
            val (sites, wholeWeb) = appData.searchSettings.persistedScope()
            browser.searchSites = sites
            browser.searchesWholeWeb = wholeWeb
            browser.setAddress(url)
            browser.setWanted(video)
            browser.go()
        }
    }
}

@Composable
private fun MovFinderApp(browser: BrowserViewModel, appData: AppDataViewModel, cast: CastViewModel) {
    var overlay by remember { mutableStateOf(Overlay.NONE) }
    var showTVsOverPlayer by remember { mutableStateOf(false) }
    val browserState by browser.state.collectAsState()

    Box(modifier = Modifier.fillMaxSize()) {
        // The hidden finder WebView. It is never shown; it just drives the search.
        // It outlives the activity in the ViewModel, so detach it from an old parent first.
        AndroidView(
            factory = {
                val view = browser.webView
                (view.parent as? ViewGroup)?.removeView(view)
                view
            },
            modifier = Modifier.size(0.dp),
        )

        // Back closes whatever is on top. Handlers composed later win.
        BackHandler(enabled = overlay != Overlay.NONE) { overlay = Overlay.NONE }

        when (overlay) {
            Overlay.NONE -> HomeScreen(
                browser = browser,
                bookmarks = appData.bookmarks,
                settings = appData.searchSettings,
                cast = cast,
                onShowSettings = { overlay = Overlay.SETTINGS },
                onShowBookmarks = { overlay = Overlay.BOOKMARKS },
                onShowTVs = { overlay = Overlay.TVS },
                onShowVideos = { overlay = Overlay.VIDEOS },
            )
            Overlay.SETTINGS -> SearchSettingsScreen(appData.searchSettings, onBack = { overlay = Overlay.NONE })
            Overlay.BOOKMARKS -> BookmarksScreen(
                appData.bookmarks,
                onBack = { overlay = Overlay.NONE },
                onPlay = { bookmark -> overlay = Overlay.NONE; browser.play(bookmark) },
            )
            Overlay.VIDEOS -> VideoListScreen(
                browser,
                onBack = { overlay = Overlay.NONE },
                onPlay = { link -> browser.play(link) },
            )
            Overlay.TVS -> CastPickerScreen(cast, onBack = { overlay = Overlay.NONE })
        }

        val playing = browserState.playing
        if (playing != null) {
            BackHandler { browser.dismissPlayer() }
            PlayerScreen(
                video = playing,
                browser = browser,
                bookmarks = appData.bookmarks,
                cast = cast,
                onDismiss = { browser.dismissPlayer() },
                onShowTVs = { showTVsOverPlayer = true },
                onPlaybackFailed = { browser.playbackFailed(playing) },
            )
            if (showTVsOverPlayer) {
                BackHandler { showTVsOverPlayer = false }
                CastPickerScreen(cast, onBack = { showTVsOverPlayer = false })
            }
        }
    }
}
