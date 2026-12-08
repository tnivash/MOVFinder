package com.local.movfinder.cast

import androidx.media3.common.Player

data class CastUiState(
    val deviceName: String? = null,
    val isConnected: Boolean = false,
    val currentId: String? = null,
    val progress: String? = null,
    val error: String? = null,
    val isPlaying: Boolean = false,
    val playbackState: Int = Player.STATE_IDLE,
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    val volume: Float = 1f,
    val sleepMinutes: Int? = null,
) {
    val isFailed: Boolean get() = playbackState == Player.STATE_IDLE && error != null && currentId != null
}
