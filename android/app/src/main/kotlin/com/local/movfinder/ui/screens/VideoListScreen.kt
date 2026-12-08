package com.local.movfinder.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import com.local.movfinder.browser.BrowserViewModel
import com.local.movfinder.browser.Candidate
import com.local.movfinder.browser.VideoLink

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VideoListScreen(browser: BrowserViewModel, onBack: () -> Unit, onPlay: (VideoLink) -> Unit) {
    val state by browser.state.collectAsState()
    Scaffold(topBar = {
        TopAppBar(
            title = { Text("Playable videos") },
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") } },
        )
    }) { padding ->
        LazyColumn(modifier = Modifier.fillMaxSize().padding(padding)) {
            items(state.playableVideos, key = { it.id }) { candidate ->
                VideoRow(candidate, onPlay)
            }
        }
    }
}

@Composable
private fun VideoRow(candidate: Candidate, onPlay: (VideoLink) -> Unit) {
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    val video = candidate.link

    Column(modifier = Modifier.fillMaxWidth().padding(16.dp, 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Surface(color = MaterialTheme.colorScheme.primary.copy(alpha = 0.15f), shape = RoundedCornerShape(50)) {
                Text(candidate.qualityName, modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp), style = MaterialTheme.typography.labelSmall)
            }
            Text(video.fileName, maxLines = 1, modifier = Modifier.weight(1f))
            Text(length(candidate.duration), style = MaterialTheme.typography.labelSmall, color = Color.Gray)
        }
        Text(
            video.url.toString(),
            style = MaterialTheme.typography.bodySmall.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace),
            color = Color.Gray,
            maxLines = 3,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = {
                clipboard.setText(AnnotatedString(video.url.toString()))
                copied = true
            }) {
                Icon(if (copied) Icons.Filled.Check else Icons.Filled.ContentCopy, contentDescription = null)
                Text(if (copied) " Copied" else " Copy")
            }
            Button(onClick = {
                val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(android.content.Intent.EXTRA_TEXT, video.url.toString())
                }
                context.startActivity(android.content.Intent.createChooser(intent, "Share"))
            }) {
                Icon(Icons.Filled.Share, contentDescription = null)
                Text(" Share")
            }
            Button(onClick = { onPlay(video) }) {
                Icon(Icons.Filled.PlayArrow, contentDescription = null)
                Text(" Play")
            }
        }
    }
}

private fun length(seconds: Double): String {
    if (!seconds.isFinite()) return "Live"
    val total = seconds.toLong()
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}


