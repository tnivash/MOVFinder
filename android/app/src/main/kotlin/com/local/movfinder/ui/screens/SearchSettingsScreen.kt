package com.local.movfinder.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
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
import androidx.compose.ui.unit.dp
import com.local.movfinder.data.SearchScope
import com.local.movfinder.data.SearchSettingsStore
import com.local.movfinder.data.SearchSite

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchSettingsScreen(settings: SearchSettingsStore, onBack: () -> Unit) {
    val scope by settings.scope.collectAsState()
    val sites by settings.sites.collectAsState()
    var newSite by remember { mutableStateOf("") }
    var rejected by remember { mutableStateOf(false) }

    fun add() {
        if (newSite.isBlank()) return
        rejected = !settings.add(newSite)
        if (!rejected) newSite = ""
    }

    Scaffold(topBar = {
        TopAppBar(
            title = { Text("Search settings") },
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") } },
        )
    }) { padding ->
        LazyColumn(modifier = Modifier.fillMaxSize().padding(padding)) {
            item {
                Text("Search in", style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(16.dp, 12.dp, 16.dp, 4.dp))
                for (option in SearchScope.entries) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(selected = scope == option, onClick = { settings.setScope(option) })
                        Text(option.title)
                    }
                }
                HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp))
            }
            item {
                Column(modifier = Modifier.padding(horizontal = 16.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextField(
                            value = newSite,
                            onValueChange = { newSite = it },
                            placeholder = { Text("Add a website") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                            enabled = scope != SearchScope.EVERYWHERE,
                        )
                        IconButton(onClick = { add() }, enabled = newSite.isNotBlank() && scope != SearchScope.EVERYWHERE) {
                            Icon(Icons.Filled.Add, contentDescription = "Add")
                        }
                    }
                    if (rejected) {
                        Text(
                            "That is not a website address. Try something like example.com.",
                            color = MaterialTheme.colorScheme.error,
                            style = MaterialTheme.typography.labelSmall,
                        )
                    } else {
                        Text(
                            "Searched from top to bottom.",
                            style = MaterialTheme.typography.labelSmall,
                            color = Color.Gray,
                        )
                    }
                }
            }
            items(sites, key = { it.id }) { site ->
                SiteRow(site, scope != SearchScope.EVERYWHERE, settings)
            }
        }
    }
}

@Composable
private fun SiteRow(site: SearchSite, enabled: Boolean, settings: SearchSettingsStore) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(site.name, modifier = Modifier.weight(1f), maxLines = 1)
        Switch(checked = site.isOn, onCheckedChange = { settings.setOn(it, site) }, enabled = enabled)
        IconButton(onClick = { settings.remove(site) }) {
            Icon(Icons.Filled.Delete, contentDescription = "Delete")
        }
    }
}


