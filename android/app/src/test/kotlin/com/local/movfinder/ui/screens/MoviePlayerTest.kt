package com.local.movfinder.ui.screens

import org.junit.Assert.assertEquals
import org.junit.Test

class MoviePlayerClockTest {
    @Test
    fun showsMinutesAndSecondsForShortVideos() {
        assertEquals("0:00", clockOf(0))
        assertEquals("0:09", clockOf(9_400))
        assertEquals("1:05", clockOf(65_000))
        assertEquals("59:59", clockOf(3_599_000))
    }

    @Test
    fun addsHoursForFeatureLengthVideos() {
        assertEquals("1:00:00", clockOf(3_600_000))
        assertEquals("2:14:07", clockOf(8_047_000))
    }

    @Test
    fun treatsNegativePositionsAsZero() {
        assertEquals("0:00", clockOf(-5_000))
    }
}
