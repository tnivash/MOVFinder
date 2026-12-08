package com.local.movfinder.browser

import com.local.movfinder.data.Bookmark

enum class BrowserPhase { IDLE, FINDING, READY, FAILED }

data class BrowserUiState(
    val phase: BrowserPhase = BrowserPhase.IDLE,
    val wanted: String = "",
    val address: String = "",
    val status: String = "",
    val playing: VideoLink? = null,
    val lastPlayed: VideoLink? = null,
    val source: Bookmark? = null,
    val playableVideos: List<Candidate> = emptyList(),
)
