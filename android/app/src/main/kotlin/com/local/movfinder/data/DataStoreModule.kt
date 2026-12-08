package com.local.movfinder.data

import android.content.Context
import androidx.datastore.preferences.preferencesDataStore

val Context.movFinderDataStore by preferencesDataStore(name = "movfinder_settings")
