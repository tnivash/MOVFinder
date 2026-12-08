package com.local.movfinder.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.mediarouter.app.MediaRouteButton
import com.google.android.gms.cast.framework.CastButtonFactory
import com.local.movfinder.cast.CastViewModel

/**
 * TV picker. Port of TVListView.swift, using the Cast SDK's own MediaRouteButton/dialog
 * for discovery instead of a hand-rolled device list (DLNA discovery is Milestone 2).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CastPickerScreen(cast: CastViewModel, onBack: () -> Unit) {
    val state by cast.state.collectAsState()
    Scaffold(topBar = {
        TopAppBar(
            title = { Text("Cast to TV") },
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") } },
        )
    }) { padding ->
        Column(
            modifier = Modifier.fillMaxSize().padding(padding).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!cast.isAvailable) {
                Text("Casting isn't available on this device (Google Play services is required).")
            } else {
                AndroidView(factory = { ctx ->
                    MediaRouteButton(ctx).apply { CastButtonFactory.setUpMediaRouteButton(ctx, this) }
                })
                Text(
                    "Tap the cast icon above to find a Chromecast on your Wi-Fi. The TV and phone must be on the same network.",
                    style = MaterialTheme.typography.bodySmall,
                    color = Color.Gray,
                )
            }
            if (state.isConnected) {
                TVRemote(cast)
            }
        }
    }
}

