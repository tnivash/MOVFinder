@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)

package com.local.movfinder.cast

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.media3.cast.CastPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.SessionManagerListener
import com.local.movfinder.browser.VideoKind
import com.local.movfinder.browser.VideoLink
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Sends the found video to a Chromecast TV and controls it, using the Google Cast SDK's
 * CastContext/SessionManager for discovery and Media3's CastPlayer to drive playback.
 * Port of TVController.swift's Chromecast path (DLNA is Milestone 2).
 */
class CastViewModel(application: Application) : AndroidViewModel(application) {

    private val _state = MutableStateFlow(CastUiState())
    val state: StateFlow<CastUiState> = _state

    val castContext: CastContext? = runCatching { CastContext.getSharedInstance(application) }.getOrNull()
    private val castPlayer: CastPlayer? = castContext?.let { CastPlayer(it) }

    private var pollJob: Job? = null
    private var sleepJob: Job? = null
    private var volumeBeforeMute = 0.25f
    private var lastRequest: Triple<String, String, List<CastSource>>? = null
    private var generation = 0

    private val sessionListener = object : SessionManagerListener<CastSession> {
        override fun onSessionStarted(session: CastSession, sessionId: String) = onConnected(session)
        override fun onSessionResumed(session: CastSession, wasSuspended: Boolean) = onConnected(session)
        override fun onSessionEnded(session: CastSession, error: Int) = onDisconnected()
        override fun onSessionSuspended(session: CastSession, reason: Int) = onDisconnected()
        override fun onSessionStarting(session: CastSession) {}
        override fun onSessionStartFailed(session: CastSession, error: Int) {
            _state.update { it.copy(error = "Could not connect to the TV (code $error).") }
        }
        override fun onSessionEnding(session: CastSession) {}
        override fun onSessionResuming(session: CastSession, sessionId: String) {}
        override fun onSessionResumeFailed(session: CastSession, error: Int) {}
    }

    private val playerListener = object : Player.Listener {
        override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
            _state.update { it.copy(error = error.localizedMessage ?: "The TV could not play this video.") }
        }
    }

    init {
        castContext?.sessionManager?.addSessionManagerListener(sessionListener, CastSession::class.java)
        castPlayer?.addListener(playerListener)
    }

    private fun onConnected(session: CastSession) {
        _state.update { it.copy(deviceName = session.castDevice?.friendlyName, isConnected = true) }
    }

    private fun onDisconnected() {
        pollJob?.cancel()
        _state.update { CastUiState() }
    }

    val isAvailable: Boolean get() = castContext != null

    /**
     * Plays the video on the chosen TV, continuing from [fromPositionMs]. Tries each copy of
     * the video in turn (see CastSource.ordered), best first.
     */
    fun send(id: String, title: String, sources: List<CastSource>, fromPositionMs: Long = 0) {
        val player = castPlayer ?: return
        if (sources.isEmpty()) return
        if (id == state.value.currentId && (state.value.progress != null ||
                state.value.playbackState in setOf(Player.STATE_READY, Player.STATE_BUFFERING))
        ) return

        generation++
        val mine = generation
        lastRequest = Triple(id, title, sources)
        _state.update { it.copy(currentId = id, progress = "Sending to the TV…", error = null, playbackState = Player.STATE_BUFFERING) }

        viewModelScope.launch {
            var lastError: String? = null
            for ((index, source) in sources.withIndex()) {
                if (mine != generation) return@launch
                _state.update {
                    it.copy(progress = if (index == 0) "Sending to the TV…" else "Trying another way (${index + 1} of ${sources.size})…")
                }
                player.setMediaItem(toMediaItem(source, title))
                player.prepare()
                player.playWhenReady = true
                val ready = awaitReady(player, mine)
                if (mine != generation) return@launch
                if (ready) {
                    _state.update { it.copy(progress = null) }
                    if (fromPositionMs > 5_000) player.seekTo(fromPositionMs)
                    startPolling(player, mine)
                    return@launch
                }
                lastError = player.playerError?.localizedMessage
            }
            _state.update {
                it.copy(
                    progress = null, playbackState = Player.STATE_IDLE,
                    error = "The TV could not play this video." + (lastError?.let { m -> " $m" } ?: ""),
                )
            }
        }
    }

    private suspend fun awaitReady(player: CastPlayer, mine: Int): Boolean {
        repeat(24) {
            if (mine != generation) return false
            when (player.playbackState) {
                Player.STATE_READY -> return true
                Player.STATE_IDLE -> if (player.playerError != null) return false
                else -> {}
            }
            delay(500)
        }
        return player.playbackState == Player.STATE_READY
    }

    private fun startPolling(player: CastPlayer, mine: Int) {
        pollJob?.cancel()
        pollJob = viewModelScope.launch {
            while (mine == generation) {
                _state.update {
                    it.copy(
                        isPlaying = player.isPlaying,
                        playbackState = player.playbackState,
                        positionMs = player.currentPosition.coerceAtLeast(0),
                        durationMs = player.duration.coerceAtLeast(0),
                        volume = player.volume,
                    )
                }
                delay(1_000)
            }
        }
    }

    fun retry() {
        val (id, title, sources) = lastRequest ?: return
        _state.update { it.copy(currentId = null) }
        send(id, title, sources)
    }

    fun togglePlayPause() {
        val player = castPlayer ?: return
        if (player.isPlaying) player.pause() else player.play()
    }

    fun skip(deltaMs: Long) {
        val player = castPlayer ?: return
        val limit = if (player.duration > 0) player.duration else Long.MAX_VALUE
        player.seekTo((player.currentPosition + deltaMs).coerceIn(0, limit))
    }

    fun seekTo(ms: Long) {
        castPlayer?.seekTo(ms.coerceAtLeast(0))
    }

    fun setVolume(level: Float) {
        val value = level.coerceIn(0f, 1f)
        _state.update { it.copy(volume = value) }
        castPlayer?.volume = value
    }

    fun toggleMute() {
        val current = state.value.volume
        if (current > 0f) {
            volumeBeforeMute = current
            setVolume(0f)
        } else {
            setVolume(volumeBeforeMute)
        }
    }

    fun setSleepTimer(minutes: Int?) {
        sleepJob?.cancel()
        _state.update { it.copy(sleepMinutes = minutes) }
        if (minutes == null) return
        sleepJob = viewModelScope.launch {
            delay(minutes * 60_000L)
            _state.update { it.copy(sleepMinutes = null) }
            castPlayer?.pause()
        }
    }

    /** Stops the TV and returns to playing on the phone. */
    fun stop() {
        generation++
        pollJob?.cancel()
        setSleepTimer(null)
        castPlayer?.stop()
        castContext?.sessionManager?.endCurrentSession(true)
        _state.update { CastUiState() }
    }

    private fun toMediaItem(source: CastSource, title: String): MediaItem {
        val link = source.link
        val mimeType = if (link.kind == VideoKind.MOV) "video/mp4" else link.mimeType
        return MediaItem.Builder()
            .setUri(link.url.toString())
            .setMimeType(mimeType)
            .setMediaMetadata(MediaMetadata.Builder().setTitle(title).build())
            .build()
    }

    override fun onCleared() {
        pollJob?.cancel()
        sleepJob?.cancel()
        castPlayer?.release()
        castContext?.sessionManager?.removeSessionManagerListener(sessionListener, CastSession::class.java)
        super.onCleared()
    }
}

