package com.local.movfinder.browser

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * A video link that was opened in a (headless) player and really can be played.
 * Direct port of Candidate.swift's data and ranking; the actual probing (which needs
 * Media3/ExoPlayer) lives in [probeCandidate].
 */
data class Candidate(
    val link: VideoLink,
    /** Seconds. [Double.POSITIVE_INFINITY] for live streams. */
    val duration: Double,
    /** Quality as in "720p", 0 when unknown. */
    val height: Double,
) {
    val id: String get() = link.id
    val isLong: Boolean get() = duration >= 60
    val isHD: Boolean get() = height >= 720
    val isLowQuality: Boolean get() = height > 0 && !isHD
    val qualityName: String get() = if (height > 0) "${height.roundToInt()}p" else "Quality unknown"

    companion object {
        /** Wide films have fewer lines than 16:9 ones, so the width counts too. */
        fun quality(width: Int, height: Int): Double {
            val short = min(kotlin.math.abs(width), kotlin.math.abs(height))
            val long = max(kotlin.math.abs(width), kotlin.math.abs(height))
            return max(short, long * 9 / 16).toDouble()
        }

        /**
         * Ads and previews are short, so take the longest. Among copies of the same
         * length, take the sharpest, preferring adaptive streams.
         */
        fun best(all: List<Candidate>): Candidate? {
            val longest = all.maxOfOrNull { it.duration } ?: return null
            return all.filter { it.duration >= longest * 0.95 }.minWithOrNull(isBetterComparator)
        }

        /**
         * What the video list shows: no short clips when there is a full video,
         * and only HD when there is an HD copy.
         */
        fun worthShowing(all: List<Candidate>): List<Candidate> {
            val full = all.filter { it.isLong }
            val videos = if (full.isEmpty()) all else full
            val sharp = videos.filter { it.isHD }
            return (if (sharp.isEmpty()) videos else sharp).sortedWith(isBetterComparator)
        }

        /** Ascending = better first: higher height, then lower link rank, then lower id. */
        val isBetterComparator: Comparator<Candidate> = Comparator { a, b ->
            when {
                a.height != b.height -> b.height.compareTo(a.height)
                a.link.rank != b.link.rank -> a.link.rank.compareTo(b.link.rank)
                else -> a.id.compareTo(b.id)
            }
        }
    }
}
