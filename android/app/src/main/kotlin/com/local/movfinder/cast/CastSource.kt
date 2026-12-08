package com.local.movfinder.cast

import com.local.movfinder.browser.Candidate
import com.local.movfinder.browser.VideoKind
import com.local.movfinder.browser.VideoLink

/** One copy of the video that could be sent to the TV. Direct port of CastSource (TVController.swift). */
data class CastSource(val link: VideoLink, val isLive: Boolean = false) {
    companion object {
        /**
         * Best copy for a TV first: the chosen one, unless an MP4 of about the same
         * quality exists, which more TVs can play.
         */
        fun ordered(chosen: VideoLink, among: List<Candidate>): List<VideoLink> {
            val mine = among.firstOrNull { it.link.id == chosen.id }
            val length = mine?.duration ?: 0.0
            val others = among
                // Copies of the same film only, never an advert or preview.
                .filter { it.link.id != chosen.id && it.duration >= length * 0.9 }
                .sortedWith(
                    compareByDescending<Candidate> { it.link.kind == VideoKind.MP4 }
                        .thenByDescending { it.height }
                )

            val links = mutableListOf(chosen)
            links.addAll(others.map { it.link })
            val first = others.firstOrNull()
            if (chosen.kind != VideoKind.MP4 && first != null && first.link.kind == VideoKind.MP4 &&
                first.height >= (mine?.height ?: 0.0) * 0.9
            ) {
                val tmp = links[0]
                links[0] = links[1]
                links[1] = tmp
            }
            return links.take(3)
        }
    }
}
