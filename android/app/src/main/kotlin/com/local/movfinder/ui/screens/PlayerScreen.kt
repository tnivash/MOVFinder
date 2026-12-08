@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)

package com.local.movfinder.ui.screens

import android.content.pm.ActivityInfo
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.local.movfinder.browser.BrowserViewModel
import com.local.movfinder.browser.VideoKind
import com.local.movfinder.browser.VideoLink
import com.local.movfinder.cast.CastViewModel
import com.local.movfinder.data.BookmarkStore

/** Local or cast playback for one found video. Port of PlayerView.swift. */
@Composable
fun PlayerScreen(
    video: VideoLink,
    browser: BrowserViewModel,
    bookmarks: BookmarkStore,
    cast: CastViewModel,
    onDismiss: () -> Unit,
    onShowTVs: () -> Unit,
    onPlaybackFailed: () -> Unit,
) {
    val context = LocalContext.current
    val activity = context.findActivity()
    val browserState by browser.state.collectAsState()
    val castState by cast.state.collectAsState()
    val clipboard = LocalClipboardManager.current
    var copied by remember { mutableStateOf(false) }
    var player by remember { mutableStateOf<ExoPlayer?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var fullscreen by remember { mutableStateOf(false) }

    DisposableEffect(Unit) {
        onDispose {
            player?.release()
            player = null
        }
    }

    // Fullscreen hides the system bars and turns the phone landscape. The activity handles
    // these configuration changes itself (see AndroidManifest), so the movie keeps playing.
    LaunchedEffect(fullscreen) {
        activity ?: return@LaunchedEffect
        runCatching {
            val controller = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
            if (fullscreen) {
                controller.systemBarsBehavior =
                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsetsCompat.Type.systemBars())
                activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            } else {
                controller.show(WindowInsetsCompat.Type.systemBars())
                activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
        }
    }

    DisposableEffect(activity) {
        onDispose {
            activity ?: return@onDispose
            runCatching {
                WindowCompat.getInsetsController(activity.window, activity.window.decorView)
                    .show(WindowInsetsCompat.Type.systemBars())
                activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
        }
    }

    // A TV takes over playback, so the phone leaves fullscreen.
    LaunchedEffect(castState.isConnected) {
        if (castState.isConnected) fullscreen = false
    }

    BackHandler(enabled = fullscreen) { fullscreen = false }

    LaunchedEffect(video.id, castState.isConnected) {
        failure = null
        copied = false
        if (castState.isConnected) {
            val position = player?.currentPosition ?: 0L
            player?.release()
            player = null
            val sources = browser.castSources(video)
            cast.send(video.id, browserState.source?.name ?: video.fileName, sources, fromPositionMs = position)
        } else {
            // Clear it before the next one is built (headersFor suspends), so the screen is
            // never left showing a player that has already been released.
            player?.release()
            player = null
            val headers = browser.headersFor(video)
            val httpFactory = DefaultHttpDataSource.Factory().setDefaultRequestProperties(headers)
            val mediaSourceFactory = DefaultMediaSourceFactory(context).setDataSourceFactory(httpFactory)
            val newPlayer = ExoPlayer.Builder(context)
                .setMediaSourceFactory(mediaSourceFactory)
                // Only the chosen movie ever plays: never move on by itself.
                .setPauseAtEndOfMediaItems(true)
                .build()
            newPlayer.repeatMode = Player.REPEAT_MODE_OFF
            val itemBuilder = MediaItem.Builder().setUri(video.url.toString())
            if (video.kind == VideoKind.HLS) itemBuilder.setMimeType(MimeTypes.APPLICATION_M3U8)
            newPlayer.setMediaItem(itemBuilder.build())
            newPlayer.addListener(object : Player.Listener {
                override fun onPlayerError(error: PlaybackException) {
                    failure = error.localizedMessage ?: "The server refused the request."
                    onPlaybackFailed()
                }
            })
            newPlayer.prepare()
            newPlayer.playWhenReady = true
            player = newPlayer
        }
    }

    // The empty pointerInput stops taps on blank areas reaching the screen underneath.
    Column(modifier = Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) {}) {
        if (!fullscreen) Row(
            modifier = Modifier.fillMaxWidth().padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            IconButton(onClick = onDismiss) { Icon(Icons.Filled.Close, contentDescription = "Close", tint = Color.White) }
            androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
            IconButton(onClick = onShowTVs) {
                Icon(Icons.Filled.Tv, contentDescription = "Cast to TV", tint = Color.White)
            }
            val source = browserState.source
            if (source != null) {
                val isSaved = bookmarks.contains(source.page)
                IconButton(onClick = { bookmarks.toggle(source) }) {
                    Icon(
                        if (isSaved) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder,
                        contentDescription = if (isSaved) "Remove bookmark" else "Bookmark",
                        tint = Color.White,
                    )
                }
            }
            IconButton(onClick = {
                clipboard.setText(AnnotatedString(video.url.toString()))
                copied = true
            }) {
                Icon(if (copied) Icons.Filled.Check else Icons.Filled.Link, contentDescription = "Copy link", tint = Color.White)
            }
            IconButton(onClick = {
                val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(android.content.Intent.EXTRA_TEXT, video.url.toString())
                }
                context.startActivity(android.content.Intent.createChooser(intent, "Share"))
            }) {
                Icon(Icons.Filled.Share, contentDescription = "Share", tint = Color.White)
            }
        }

        Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
            when {
                castState.isConnected -> Column(modifier = Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
                    TVRemote(cast)
                }
                failure != null -> Column(
                    modifier = Modifier.fillMaxSize().padding(24.dp),
                    verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text("Cannot play this link", color = Color.White)
                    Text(failure ?: "", color = Color.Gray)
                }
                else -> player?.let { current ->
                    MoviePlayer(
                        player = current,
                        isFullscreen = fullscreen,
                        onToggleFullscreen = { fullscreen = !fullscreen },
                    )
                }
            }
        }
    }
}



