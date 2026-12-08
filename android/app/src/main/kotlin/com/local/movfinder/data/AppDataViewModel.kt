package com.local.movfinder.data

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope

/** Holds the on-device stores (bookmarks, search settings) so they survive configuration changes. */
class AppDataViewModel(application: Application) : AndroidViewModel(application) {
    val bookmarks = BookmarkStore(application.movFinderDataStore, viewModelScope)
    val searchSettings = SearchSettingsStore(application.movFinderDataStore, viewModelScope)
}
