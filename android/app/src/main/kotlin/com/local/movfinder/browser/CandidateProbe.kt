@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)

package com.local.movfinder.browser

import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * Loads the video in a silent, headless ExoPlayer and reports whether it really plays.
 * Null when it does not become ready to play. Port of Candidate.probe (Candidate.swift),
 * using Media3's ExoPlayer in place of AVPlayerItem.
 */
suspend fun probeCandidate(context: Context, link: VideoLink, headers: Map<String, String>): Candidate? =
    withContext(Dispatchers.Main) {
        val httpFactory = DefaultHttpDataSource.Factory().setDefaultRequestProperties(headers)
        val mediaSourceFactory = DefaultMediaSourceFactory(context).setDataSourceFactory(httpFactory)
        val player = ExoPlayer.Builder(context).setMediaSourceFactory(mediaSourceFactory).build()
        try {
            player.volume = 0f
            val itemBuilder = MediaItem.Builder().setUri(link.url.toString())
            if (link.kind == VideoKind.HLS) itemBuilder.setMimeType(MimeTypes.APPLICATION_M3U8)
            player.setMediaItem(itemBuilder.build())
            player.prepare()

            // Up to 8 seconds to know whether the link plays at all.
            var waited = 0
            while (waited < 8_000 && player.playbackState != Player.STATE_READY && player.playerError == null) {
                delay(100)
                waited += 100
            }
            if (player.playerError != null || player.playbackState != Player.STATE_READY) return@withContext null

            // The picture size can arrive a moment after the player is ready.
            var sizeWait = 0
            while (sizeWait < 1_500 && player.videoSize.height == 0) {
                delay(100)
                sizeWait += 100
            }
            var height = Candidate.quality(player.videoSize.width, player.videoSize.height)
            if (link.kind == VideoKind.HLS) {
                val variantMax = player.currentTracks.groups
                    .filter { it.type == C.TRACK_TYPE_VIDEO }
                    .flatMap { group -> (0 until group.length).map { group.getTrackFormat(it) } }
                    .maxOfOrNull { Candidate.quality(it.width, it.height) } ?: 0.0
                height = maxOf(height, variantMax)
            }
            val durationMs = player.duration
            val duration = if (durationMs == C.TIME_UNSET || durationMs < 0) Double.POSITIVE_INFINITY else durationMs / 1000.0
            Candidate(link, duration, height)
        } finally {
            player.release()
        }
    }

