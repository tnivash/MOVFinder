package com.local.movfinder.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import com.local.movfinder.cast.CastUiState
import com.local.movfinder.cast.CastViewModel
import java.util.concurrent.TimeUnit

/** Remote control for the video on the TV. Port of TVRemoteView (TVViews.swift). */
@Composable
fun TVRemote(cast: CastViewModel) {
    val state by cast.state.collectAsState()
    if (!state.isConnected) return

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(22.dp))
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.Tv, contentDescription = null)
            Text("On ${state.deviceName ?: "TV"}", style = MaterialTheme.typography.titleMedium)
        }

        when {
            state.progress != null -> Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                CircularProgressIndicator(modifier = Modifier.padding(2.dp))
                Text(state.progress ?: "", style = MaterialTheme.typography.bodySmall)
            }
            state.currentId == null -> Text(
                "Connected. Play a movie to watch it here.",
                style = MaterialTheme.typography.bodySmall,
            )
            state.isFailed -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(state.error ?: "The TV could not play this video.", color = MaterialTheme.colorScheme.error)
                TextButton(onClick = { cast.retry() }) { Text("Try again") }
                TextButton(onClick = { cast.stop() }) { Text("Play on phone instead") }
            }
            else -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (state.durationMs > 0) Timeline(state, cast)
                Transport(state, cast)
            }
        }

        Volume(state, cast)
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SleepMenu(state, cast)
            TextButton(onClick = { cast.stop() }) { Text("Stop casting") }
        }
    }
}

@Composable
private fun Timeline(state: CastUiState, cast: CastViewModel) {
    var seeking by remember { mutableStateOf<Float?>(null) }
    Column {
        Slider(
            value = seeking ?: (state.positionMs.toFloat() / state.durationMs.toFloat().coerceAtLeast(1f)),
            onValueChange = { seeking = it },
            onValueChangeFinished = {
                seeking?.let { cast.seekTo((it * state.durationMs).toLong()) }
                seeking = null
            },
        )
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(clock(seeking?.let { (it * state.durationMs).toLong() } ?: state.positionMs), style = MaterialTheme.typography.labelSmall)
            Text(clock(state.durationMs), style = MaterialTheme.typography.labelSmall)
        }
    }
}

@Composable
private fun Transport(state: CastUiState, cast: CastViewModel) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(onClick = { cast.seekTo(0) }) { Icon(Icons.Filled.Replay, contentDescription = "Start again") }
        IconButton(onClick = { cast.skip(-30_000) }) { Text("-30s") }
        IconButton(onClick = { cast.togglePlayPause() }) {
            Icon(if (state.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, contentDescription = "Play/Pause")
        }
        IconButton(onClick = { cast.skip(30_000) }) { Text("+30s") }
        IconButton(onClick = { cast.skip(600_000) }) { Text("+10m") }
    }
}

@Composable
private fun Volume(state: CastUiState, cast: CastViewModel) {
    var dragging by remember { mutableStateOf<Float?>(null) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        IconButton(onClick = { cast.toggleMute() }) {
            Icon(if (state.volume > 0f) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff, contentDescription = "Mute")
        }
        Slider(
            value = dragging ?: state.volume,
            onValueChange = { dragging = it },
            onValueChangeFinished = {
                dragging?.let { cast.setVolume(it) }
                dragging = null
            },
            modifier = Modifier.weight(1f),
        )
        Text("${((dragging ?: state.volume) * 100).toInt()}%", style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
private fun SleepMenu(state: CastUiState, cast: CastViewModel) {
    var expanded by remember { mutableStateOf(false) }
    TextButton(onClick = { expanded = true }) {
        Text(state.sleepMinutes?.let { "Sleep: $it min" } ?: "Sleep timer")
    }
    DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
        DropdownMenuItem(text = { Text("Off") }, onClick = { cast.setSleepTimer(null); expanded = false })
        for (minutes in listOf(15, 30, 60, 90)) {
            DropdownMenuItem(
                text = { Text("Pause in $minutes minutes") },
                onClick = { cast.setSleepTimer(minutes); expanded = false },
            )
        }
    }
}

private fun clock(ms: Long): String {
    val totalSeconds = TimeUnit.MILLISECONDS.toSeconds(ms.coerceAtLeast(0))
    val h = totalSeconds / 3600
    val m = (totalSeconds % 3600) / 60
    val s = totalSeconds % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

