@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)

package com.local.movfinder.ui.screens

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeDown
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Brightness6
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.local.movfinder.ui.theme.MovTheme
import kotlinx.coroutines.delay

private const val SEEK_STEP_MS = 10_000L
private const val CONTROLS_TIMEOUT_MS = 3_000L
private const val VOLUME_STEP = 0.1f

/** Transient feedback shown while swiping for volume or brightness. */
private data class Hud(val label: String, val value: Float, val icon: ImageVector)

/**
 * The movie player: one movie, custom controls, no playlist.
 *
 * Media3's own controller is switched off so there are no previous/next buttons and no way
 * to reach anything but the movie that was chosen. The caller keeps ownership of [player].
 */
@Composable
fun MoviePlayer(
    player: ExoPlayer,
    isFullscreen: Boolean,
    onToggleFullscreen: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val activity = LocalContext.current.findActivity()
    var controlsVisible by remember { mutableStateOf(true) }
    var isPlaying by remember { mutableStateOf(player.isPlaying) }
    var ended by remember { mutableStateOf(false) }
    var positionMs by remember { mutableLongStateOf(0L) }
    var durationMs by remember { mutableLongStateOf(0L) }
    /** Set while a finger is on the timeline, so playback updates do not fight the drag. */
    var scrubMs by remember { mutableStateOf<Long?>(null) }
    var volume by remember { mutableFloatStateOf(player.volume) }
    var volumeBeforeMute by remember { mutableFloatStateOf(if (player.volume > 0f) player.volume else 1f) }
    var brightness by remember { mutableFloatStateOf(activity.currentBrightness()) }
    var hud by remember { mutableStateOf<Hud?>(null) }

    fun showControls() {
        controlsVisible = true
    }

    fun seekTo(target: Long) {
        val limit = if (durationMs > 0) durationMs else Long.MAX_VALUE
        val clamped = target.coerceIn(0, limit)
        player.seekTo(clamped)
        positionMs = clamped
        if (clamped < limit) ended = false
    }

    fun seekBy(deltaMs: Long) {
        seekTo(player.currentPosition + deltaMs)
        showControls()
    }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(playing: Boolean) {
                isPlaying = playing
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                ended = playbackState == Player.STATE_ENDED
                if (ended) controlsVisible = true
                if (playbackState == Player.STATE_READY) {
                    durationMs = player.duration.coerceAtLeast(0)
                }
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }

    // Smooth timeline updates, and the only source of the clock while not scrubbing.
    LaunchedEffect(player) {
        while (true) {
            if (scrubMs == null) positionMs = player.currentPosition.coerceAtLeast(0)
            durationMs = player.duration.takeIf { it > 0 } ?: 0L
            delay(200)
        }
    }

    // Controls fade away while the movie plays, and come back on a tap.
    LaunchedEffect(controlsVisible, isPlaying, scrubMs, ended) {
        if (controlsVisible && isPlaying && scrubMs == null && !ended) {
            delay(CONTROLS_TIMEOUT_MS)
            controlsVisible = false
        }
    }

    // Swiping sets the window's brightness; give the screen back to the system on the way out,
    // or the whole app stays at the movie's brightness.
    DisposableEffect(activity) {
        val original = activity?.window?.attributes?.screenBrightness
        onDispose {
            val window = activity?.window ?: return@onDispose
            runCatching {
                val attributes = window.attributes
                attributes.screenBrightness =
                    original ?: android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                window.attributes = attributes
            }
        }
    }

    LaunchedEffect(hud) {
        if (hud != null) {
            delay(900)
            hud = null
        }
    }

    Box(modifier = modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    useController = false
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setKeepContentOnPlayerReset(true)
                    this.player = player
                    keepScreenOn = player.isPlaying
                }
            },
            // The screen must not lock in the middle of a movie.
            update = { view ->
                view.player = player
                view.keepScreenOn = isPlaying
            },
            modifier = Modifier.fillMaxSize(),
        )

        // Gestures. `draggable` is used rather than a second tap detector because
        // detectTapGestures consumes the pointer down, which would starve a drag detector
        // living in another pointerInput node.
        var layoutSize by remember { mutableStateOf(IntSize.Zero) }
        var dragOnLeft by remember { mutableStateOf(false) }
        val dragState = rememberDraggableState { dragAmount ->
            // Up is more; swiping the full height covers twice the range.
            val step = -dragAmount / layoutSize.height.coerceAtLeast(1).toFloat() * 2f
            if (dragOnLeft) {
                brightness = (brightness + step).coerceIn(0.01f, 1f)
                activity.applyBrightness(brightness)
                hud = Hud("Brightness", brightness, Icons.Filled.Brightness6)
            } else {
                volume = (volume + step).coerceIn(0f, 1f)
                player.volume = volume
                if (volume > 0f) volumeBeforeMute = volume
                hud = Hud(
                    "Volume",
                    volume,
                    if (volume > 0f) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,
                )
            }
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .onSizeChanged { layoutSize = it }
                .draggable(
                    state = dragState,
                    orientation = Orientation.Vertical,
                    onDragStarted = { start -> dragOnLeft = start.x < layoutSize.width / 2f },
                )
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = { controlsVisible = !controlsVisible },
                        onDoubleTap = { offset ->
                            if (offset.x < size.width / 2f) seekBy(-SEEK_STEP_MS) else seekBy(SEEK_STEP_MS)
                        },
                    )
                },
        )

        hud?.let { current ->
            Column(
                modifier = Modifier
                    .align(Alignment.Center)
                    .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(16.dp))
                    .padding(horizontal = 20.dp, vertical = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Icon(current.icon, contentDescription = current.label, tint = Color.White)
                Text(
                    "${(current.value * 100).toInt()}%",
                    color = Color.White,
                    fontWeight = FontWeight.SemiBold,
                )
            }
        }

        AnimatedVisibility(
            visible = controlsVisible && !ended,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.fillMaxSize(),
        ) {
            Controls(
                isPlaying = isPlaying,
                positionMs = scrubMs ?: positionMs,
                durationMs = durationMs,
                volume = volume,
                isFullscreen = isFullscreen,
                onPlayPause = {
                    if (player.isPlaying) player.pause() else player.play()
                    showControls()
                },
                onRewind = { seekBy(-SEEK_STEP_MS) },
                onForward = { seekBy(SEEK_STEP_MS) },
                onScrub = { value -> scrubMs = value },
                onScrubFinished = {
                    scrubMs?.let { seekTo(it) }
                    scrubMs = null
                },
                onVolume = { value ->
                    volume = value.coerceIn(0f, 1f)
                    player.volume = volume
                    if (volume > 0f) volumeBeforeMute = volume
                    showControls()
                },
                onToggleMute = {
                    volume = if (volume > 0f) {
                        volumeBeforeMute = volume
                        0f
                    } else {
                        volumeBeforeMute
                    }
                    player.volume = volume
                    showControls()
                },
                onToggleFullscreen = {
                    onToggleFullscreen()
                    showControls()
                },
            )
        }

        if (ended) {
            // The movie is over: nothing else starts on its own.
            Column(
                modifier = Modifier.align(Alignment.Center),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                IconButton(
                    onClick = {
                        seekTo(0)
                        player.play()
                    },
                    modifier = Modifier.size(84.dp),
                ) {
                    Icon(
                        Icons.Filled.Replay,
                        contentDescription = "Replay",
                        tint = Color.White,
                        modifier = Modifier.size(64.dp),
                    )
                }
                Text("Replay", color = Color.White, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun Controls(
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    volume: Float,
    isFullscreen: Boolean,
    onPlayPause: () -> Unit,
    onRewind: () -> Unit,
    onForward: () -> Unit,
    onScrub: (Long) -> Unit,
    onScrubFinished: () -> Unit,
    onVolume: (Float) -> Unit,
    onToggleMute: () -> Unit,
    onToggleFullscreen: () -> Unit,
) {
    Box(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier.align(Alignment.Center),
            horizontalArrangement = Arrangement.spacedBy(28.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onRewind, modifier = Modifier.size(56.dp)) {
                Icon(
                    Icons.Filled.Replay10,
                    contentDescription = "Rewind 10 seconds",
                    tint = Color.White,
                    modifier = Modifier.size(40.dp),
                )
            }
            IconButton(onClick = onPlayPause, modifier = Modifier.size(76.dp)) {
                Icon(
                    if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    contentDescription = if (isPlaying) "Pause" else "Play",
                    tint = Color.White,
                    modifier = Modifier.size(60.dp),
                )
            }
            IconButton(onClick = onForward, modifier = Modifier.size(56.dp)) {
                Icon(
                    Icons.Filled.Forward10,
                    contentDescription = "Forward 10 seconds",
                    tint = Color.White,
                    modifier = Modifier.size(40.dp),
                )
            }
        }

        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(Color.Black.copy(alpha = 0.45f))
                .padding(horizontal = 16.dp, vertical = 10.dp),
        ) {
            // A live stream has no duration, so there is nothing to seek within.
            Slider(
                value = if (durationMs > 0) positionMs.coerceIn(0, durationMs).toFloat() else 0f,
                onValueChange = { onScrub(it.toLong()) },
                onValueChangeFinished = onScrubFinished,
                valueRange = 0f..(durationMs.takeIf { it > 0 }?.toFloat() ?: 1f),
                enabled = durationMs > 0,
                colors = SliderDefaults.colors(
                    thumbColor = MovTheme.accent,
                    activeTrackColor = MovTheme.accent,
                ),
            )
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(clockOf(positionMs), color = Color.White, style = MaterialTheme.typography.labelMedium)
                Text(" / ", color = Color.Gray, style = MaterialTheme.typography.labelMedium)
                Text(
                    if (durationMs > 0) clockOf(durationMs) else "--:--",
                    color = Color.Gray,
                    style = MaterialTheme.typography.labelMedium,
                )
                Spacer(Modifier.weight(1f))
                IconButton(onClick = onToggleFullscreen) {
                    Icon(
                        if (isFullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
                        contentDescription = if (isFullscreen) "Exit fullscreen" else "Fullscreen",
                        tint = Color.White,
                    )
                }
            }
            // Volume keeps its own row: five controls plus the clock do not fit the width
            // of a phone held upright.
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onToggleMute) {
                    Icon(
                        if (volume > 0f) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,
                        contentDescription = if (volume > 0f) "Mute" else "Unmute",
                        tint = Color.White,
                    )
                }
                IconButton(onClick = { onVolume(volume - VOLUME_STEP) }) {
                    Icon(
                        Icons.AutoMirrored.Filled.VolumeDown,
                        contentDescription = "Volume down",
                        tint = Color.White,
                    )
                }
                Slider(
                    value = volume,
                    onValueChange = onVolume,
                    valueRange = 0f..1f,
                    modifier = Modifier.weight(1f),
                    colors = SliderDefaults.colors(
                        thumbColor = MovTheme.accent,
                        activeTrackColor = MovTheme.accent,
                    ),
                )
                IconButton(onClick = { onVolume(volume + VOLUME_STEP) }) {
                    Icon(
                        Icons.AutoMirrored.Filled.VolumeUp,
                        contentDescription = "Volume up",
                        tint = Color.White,
                    )
                }
                Text(
                    "${(volume * 100).toInt()}%",
                    color = Color.Gray,
                    style = MaterialTheme.typography.labelSmall,
                )
            }
        }
    }
}

internal fun clockOf(ms: Long): String {
    val total = (ms / 1000).coerceAtLeast(0)
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

internal fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}

/** -1 means "follow the system", which has no number to show, so start in the middle. */
private fun Activity?.currentBrightness(): Float {
    val value = this?.window?.attributes?.screenBrightness ?: return 0.5f
    return if (value < 0f) 0.5f else value
}

private fun Activity?.applyBrightness(value: Float) {
    val window = this?.window ?: return
    runCatching {
        val attributes = window.attributes
        attributes.screenBrightness = value.coerceIn(0.01f, 1f)
        window.attributes = attributes
    }
}

