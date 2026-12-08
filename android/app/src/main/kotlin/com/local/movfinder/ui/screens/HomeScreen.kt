package com.local.movfinder.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.automirrored.filled.ViewList
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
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
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.local.movfinder.browser.BrowserPhase
import com.local.movfinder.browser.BrowserViewModel
import com.local.movfinder.cast.CastViewModel
import com.local.movfinder.data.Bookmark
import com.local.movfinder.data.BookmarkStore
import com.local.movfinder.data.SearchSettingsStore
import com.local.movfinder.ui.components.BigButton
import com.local.movfinder.ui.components.TileButton
import com.local.movfinder.ui.theme.CinemaBackground
import com.local.movfinder.ui.theme.MovTheme

@Composable
fun HomeScreen(
    browser: BrowserViewModel,
    bookmarks: BookmarkStore,
    settings: SearchSettingsStore,
    cast: CastViewModel,
    onShowSettings: () -> Unit,
    onShowBookmarks: () -> Unit,
    onShowTVs: () -> Unit,
    onShowVideos: () -> Unit,
) {
    val state by browser.state.collectAsState()

    fun find() {
        browser.searchSites = settings.activeSites.value
        browser.searchesWholeWeb = settings.searchesWholeWeb.value
        browser.go()
    }

    Surface(modifier = Modifier.fillMaxSize(), color = MovTheme.backgroundColor) {
        Box(modifier = Modifier.fillMaxSize()) {
            CinemaBackground()
            when (state.phase) {
                BrowserPhase.IDLE -> StartContent(browser, bookmarks, settings, cast, onShowSettings, onShowBookmarks, onShowTVs, ::find)
                BrowserPhase.FINDING -> FindingContent(browser)
                BrowserPhase.FAILED -> FailedContent(browser, onShowSettings, ::find)
                BrowserPhase.READY -> ReadyContent(browser, bookmarks, cast, onShowTVs, onShowVideos)
            }
        }
    }
}

@Composable
private fun StartContent(
    browser: BrowserViewModel,
    bookmarks: BookmarkStore,
    settings: SearchSettingsStore,
    cast: CastViewModel,
    onShowSettings: () -> Unit,
    onShowBookmarks: () -> Unit,
    onShowTVs: () -> Unit,
    find: () -> Unit,
) {
    val state by browser.state.collectAsState()
    val castState by cast.state.collectAsState()
    val summary by settings.summary.collectAsState()
    val bookmarkItems by bookmarks.items.collectAsState()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .widthIn(max = 560.dp)
            .padding(horizontal = 24.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Movie, contentDescription = null, tint = MovTheme.accent)
            Spacer(Modifier.padding(horizontal = 4.dp))
            Text("MOVFinder", color = MovTheme.accent, fontWeight = FontWeight.Bold)
            Spacer(Modifier.weight(1f))
            IconButton(onClick = onShowSettings) {
                Icon(Icons.Filled.Settings, contentDescription = "Search settings", tint = Color.White.copy(alpha = 0.7f))
            }
        }

        Spacer(Modifier.height(36.dp))
        Text(
            "What movie do you want to watch?",
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Black,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(24.dp))

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color.White.copy(alpha = 0.1f), CircleShape)
                .padding(horizontal = 20.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Search, contentDescription = null, tint = Color.Gray)
            TextField(
                value = state.wanted,
                onValueChange = browser::setWanted,
                modifier = Modifier.weight(1f),
                placeholder = { Text("Movie name") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { find() }),
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = Color.Transparent,
                    unfocusedContainerColor = Color.Transparent,
                    focusedIndicatorColor = Color.Transparent,
                    unfocusedIndicatorColor = Color.Transparent,
                ),
            )
            if (state.wanted.isNotEmpty()) {
                IconButton(onClick = { browser.setWanted("") }) {
                    Icon(Icons.Filled.Clear, contentDescription = "Clear", tint = Color.Gray)
                }
            }
        }

        Spacer(Modifier.height(24.dp))
        BigButton(text = "Watch now", icon = Icons.Filled.PlayArrow, enabled = state.wanted.isNotBlank()) { find() }

        Spacer(Modifier.height(16.dp))
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.weight(1f)) { TileButton("Saved", Icons.Filled.Bookmark, onShowBookmarks) }
            Box(Modifier.weight(1f)) { TileButton("Websites", Icons.Filled.Language, onShowSettings) }
            Box(Modifier.weight(1f)) { TileButton(castState.deviceName ?: "Cast to TV", Icons.Filled.Tv, onShowTVs) }
        }

        Spacer(Modifier.height(16.dp))
        Text(summary, style = MaterialTheme.typography.bodySmall, color = Color.Gray)

        Spacer(Modifier.height(16.dp))
        TVRemote(cast)

        if (bookmarkItems.isNotEmpty()) {
            Spacer(Modifier.height(20.dp))
            Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Saved movies", style = MaterialTheme.typography.titleMedium)
                for (bookmark in bookmarkItems.take(4)) {
                    SavedRow(bookmark) { browser.play(bookmark) }
                }
            }
        }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun SavedRow(bookmark: Bookmark, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(16.dp))
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        IconButton(onClick = onClick) {
            Icon(Icons.Filled.PlayArrow, contentDescription = "Play", tint = MovTheme.accent)
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(bookmark.name, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Text(
                runCatching { java.net.URI(bookmark.page).host }.getOrNull() ?: "",
                style = MaterialTheme.typography.labelSmall,
                color = Color.Gray,
            )
        }
    }
}

@Composable
private fun FindingContent(browser: BrowserViewModel) {
    val state by browser.state.collectAsState()
    Column(
        modifier = Modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        CircularProgressIndicator(color = MovTheme.accent)
        Spacer(Modifier.height(24.dp))
        if (state.wanted.isNotBlank()) {
            Text(state.wanted, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(12.dp))
        }
        Text(state.status, color = Color.Gray, textAlign = TextAlign.Center)
        Spacer(Modifier.height(24.dp))
        OutlinedButton(onClick = { browser.home() }) { Text("Cancel") }
    }
}

@Composable
private fun FailedContent(browser: BrowserViewModel, onShowSettings: () -> Unit, find: () -> Unit) {
    val state by browser.state.collectAsState()
    Column(
        modifier = Modifier.fillMaxSize().padding(32.dp).widthIn(max = 500.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(Icons.Filled.Movie, contentDescription = null, tint = MovTheme.accent, modifier = Modifier.height(64.dp))
        Spacer(Modifier.height(20.dp))
        Text(state.status, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(20.dp))
        BigButton(text = "Try again", icon = Icons.Filled.Refresh) { find() }
        Spacer(Modifier.height(8.dp))
        TextButton(onClick = { browser.backToStart() }) { Text("Change search") }
        TextButton(onClick = onShowSettings) { Text("Search settings") }
    }
}

@Composable
private fun ReadyContent(
    browser: BrowserViewModel,
    bookmarks: BookmarkStore,
    cast: CastViewModel,
    onShowTVs: () -> Unit,
    onShowVideos: () -> Unit,
) {
    val state by browser.state.collectAsState()
    val clipboard = LocalClipboardManager.current
    var copied by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .widthIn(max = 560.dp)
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        val video = state.lastPlayed
        if (video != null) {
            Spacer(Modifier.height(48.dp))
            Icon(Icons.Filled.Movie, contentDescription = null, tint = MovTheme.accent, modifier = Modifier.height(56.dp))
            Spacer(Modifier.height(16.dp))
            Text(
                state.source?.name ?: video.fileName,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(20.dp))
            BigButton(text = "Play again", icon = Icons.Filled.PlayArrow) { browser.play(video) }
            Spacer(Modifier.height(16.dp))
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                val source = state.source
                if (source != null) {
                    val isSaved = bookmarks.contains(source.page)
                    Box(Modifier.weight(1f)) {
                        TileButton(
                            if (isSaved) "Saved" else "Save",
                            if (isSaved) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder,
                        ) { bookmarks.toggle(source) }
                    }
                }
                Box(Modifier.weight(1f)) { TileButton("Cast", Icons.Filled.Tv, onShowTVs) }
                Box(Modifier.weight(1f)) { TileButton("Videos (${state.playableVideos.size})", Icons.AutoMirrored.Filled.ViewList, onShowVideos) }
                Box(Modifier.weight(1f)) {
                    TileButton(if (copied) "Copied" else "Copy link", if (copied) Icons.Filled.Check else Icons.Filled.Link) {
                        clipboard.setText(AnnotatedString(video.url.toString()))
                        copied = true
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
            TVRemote(cast)
        }
        Spacer(Modifier.height(16.dp))
        TextButton(onClick = { browser.home() }) {
            Icon(Icons.Filled.Search, contentDescription = null)
            Spacer(Modifier.padding(horizontal = 3.dp))
            Text("Search another movie")
        }
        Spacer(Modifier.height(16.dp))
    }
}

