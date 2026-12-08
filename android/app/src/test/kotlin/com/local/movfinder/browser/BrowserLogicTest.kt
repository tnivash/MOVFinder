package com.local.movfinder.browser

import com.local.movfinder.cast.CastSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.URI

class VideoLinkTest {
    @Test
    fun classifiesByExtension() {
        assertEquals(VideoKind.MP4, VideoLink.make("https://x.com/a.mp4", "link")?.kind)
        assertEquals(VideoKind.HLS, VideoLink.make("https://x.com/a.m3u8", "link")?.kind)
        assertEquals(VideoKind.MOV, VideoLink.make("https://x.com/a.mov", "link")?.kind)
        assertNull(VideoLink.make("https://x.com/a.ts", "link"))
        assertNull(VideoLink.make("https://x.com/a.jpg", "link"))
    }

    @Test
    fun hintDecidesUnknownExtensions() {
        assertNull(VideoLink.make("https://x.com/stream", "link"))
        assertEquals(VideoKind.OTHER, VideoLink.make("https://x.com/stream", "player")?.kind)
        assertEquals(VideoKind.OTHER, VideoLink.make("https://x.com/stream", "media")?.kind)
        assertEquals(VideoKind.HLS, VideoLink.make("https://x.com/stream", "hls")?.kind)
    }

    @Test
    fun rejectsAdHostsAndNonHttpSchemes() {
        assertNull(VideoLink.make("https://doubleclick.net/a.mp4", "link"))
        assertNull(VideoLink.make("ftp://x.com/a.mp4", "link"))
    }
}

class AdBlockerTest {
    @Test
    fun matchesOnlyWholeDomains() {
        assertTrue(AdBlocker.isAd("https://doubleclick.net/x"))
        assertTrue(AdBlocker.isAd("https://ads.doubleclick.net/x"))
        assertFalse(AdBlocker.isAd("https://notdoubleclick.net/x"))
        assertFalse(AdBlocker.isAd("https://example.com/x"))
    }
}

class WebsiteAddressTest {
    @Test
    fun acceptsBareDomainsAndFullUrls() {
        assertEquals("https", WebsiteAddress.parse("example.com")?.scheme)
        assertEquals("example.com", WebsiteAddress.parse("example.com")?.host)
        assertEquals("http", WebsiteAddress.parse("http://example.com")?.scheme)
    }

    @Test
    fun rejectsNamesAndSpaces() {
        assertNull(WebsiteAddress.parse("The Matrix"))
        assertNull(WebsiteAddress.parse("notadomain"))
        assertNull(WebsiteAddress.parse(""))
    }
}

class LinkMatcherTest {
    @Test
    fun scoreRequiresExactNumbersAndMostWords() {
        assertNotNull(LinkMatcher.score("Big Race Episode 2", "big race episode 2"))
        assertNull(LinkMatcher.score("Big Race Episode 12", "big race episode 2"))
        assertNotNull(LinkMatcher.score("Cooking pasta at home", "cooking pasta"))
    }

    @Test
    fun rankedPicksTheRequestedVideoOnTheSameSite() {
        val site = URI("https://example.com/index.html")
        val links = listOf(
            LinkMatcher.Link("https://example.com/wrong.html", "Big Race Episode 12"),
            LinkMatcher.Link("https://example.com/page.html", "Big Race Episode 2"),
            LinkMatcher.Link("https://ads.example.net/x", "Big Race Episode 2"),
        )
        val ranked = LinkMatcher.ranked(links, "Big Race Episode 2", site, null)
        assertEquals(1, ranked.size)
        assertEquals("https://example.com/page.html", ranked[0].toString())
    }

    @Test
    fun rankedWithoutSiteSkipsUnplayableServices() {
        val links = listOf(
            LinkMatcher.Link("https://youtube.com/watch?v=1", "The Matrix"),
            LinkMatcher.Link("https://another.com/movie", "The Matrix full movie"),
        )
        val ranked = LinkMatcher.ranked(links, "The Matrix", null, null)
        assertEquals(listOf(URI("https://another.com/movie")), ranked)
    }

    @Test
    fun unwrapsDuckDuckGoRedirects() {
        val links = listOf(
            LinkMatcher.Link("https://duckduckgo.com/l/?uddg=https%3A%2F%2Ffilms.com%2Fmatrix", "The Matrix"),
        )
        val ranked = LinkMatcher.ranked(links, "The Matrix", null, null)
        assertEquals(listOf(URI("https://films.com/matrix")), ranked)
    }

    @Test
    fun skipsSearchPages() {
        val links = listOf(
            LinkMatcher.Link("https://films.com/search?q=matrix", "The Matrix"),
            LinkMatcher.Link("https://films.com/results?s=matrix", "The Matrix"),
        )
        assertTrue(LinkMatcher.ranked(links, "The Matrix", null, null).isEmpty())
    }

    @Test
    fun keepsSearchResultOrderForEqualScores() {
        val links = listOf(
            LinkMatcher.Link("https://first.com/matrix", "The Matrix"),
            LinkMatcher.Link("https://second.com/matrix", "The Matrix"),
        )
        val ranked = LinkMatcher.ranked(links, "The Matrix", null, null)
        assertEquals(listOf(URI("https://first.com/matrix"), URI("https://second.com/matrix")), ranked)
    }
}

class CandidateTest {
    private fun candidate(url: String, duration: Double, height: Double, kind: VideoKind = VideoKind.MP4): Candidate {
        val link = VideoLink(URI(url), kind, fromPlayer = false)
        return Candidate(link, duration, height)
    }

    @Test
    fun bestSkipsShortAdsAndPrefersSharpest() {
        val ad = candidate("https://x.com/ad.mp4", duration = 8.0, height = 1080.0)
        val low = candidate("https://x.com/low.mp4", duration = 90.0, height = 360.0)
        val sharp = candidate("https://x.com/sharp.mp4", duration = 90.0, height = 720.0)
        val best = Candidate.best(listOf(ad, low, sharp))
        assertEquals("https://x.com/sharp.mp4", best?.id)
    }

    @Test
    fun worthShowingKeepsOnlyHDWhenAnHDCopyExists() {
        val low = candidate("https://x.com/low.mp4", duration = 90.0, height = 360.0)
        val hd = candidate("https://x.com/hd.mp4", duration = 90.0, height = 1080.0)
        val shown = Candidate.worthShowing(listOf(low, hd))
        assertEquals(listOf(hd), shown)
    }

    @Test
    fun worthShowingDropsShortClipsWhenAFullVideoExists() {
        val clip = candidate("https://x.com/clip.mp4", duration = 10.0, height = 1080.0)
        val full = candidate("https://x.com/full.mp4", duration = 3600.0, height = 1080.0)
        assertEquals(listOf(full), Candidate.worthShowing(listOf(clip, full)))
    }

    @Test
    fun worthShowingFallsBackToShortClipsWhenThatIsAll() {
        val clip = candidate("https://x.com/clip.mp4", duration = 10.0, height = 480.0)
        assertEquals(listOf(clip), Candidate.worthShowing(listOf(clip)))
    }

    @Test
    fun liveStreamsCountAsLong() {
        val live = candidate("https://x.com/live.m3u8", duration = Double.POSITIVE_INFINITY, height = 720.0, kind = VideoKind.HLS)
        assertTrue(live.isLong)
        assertEquals("Live is shown without a length", "720p", live.qualityName)
    }
}

class VideoLinkRankTest {
    private fun link(url: String, kind: VideoKind, fromPlayer: Boolean) =
        VideoLink(URI(url), kind, fromPlayer)

    @Test
    fun playerLinksOutrankScrapedOnes() {
        val fromPlayer = link("https://x.com/a.mp4", VideoKind.MP4, fromPlayer = true)
        val scraped = link("https://x.com/b.m3u8", VideoKind.HLS, fromPlayer = false)
        assertTrue(fromPlayer.rank < scraped.rank)
    }

    @Test
    fun adaptiveStreamsOutrankProgressiveOnes() {
        val hls = link("https://x.com/a.m3u8", VideoKind.HLS, fromPlayer = true)
        val mp4 = link("https://x.com/a.mp4", VideoKind.MP4, fromPlayer = true)
        assertTrue(hls.rank < mp4.rank)
    }

    @Test
    fun unplayableFormatsAreMarkedSo() {
        assertFalse(VideoKind.WEBM.isPlayable)
        assertFalse(VideoKind.MKV.isPlayable)
        assertFalse(VideoKind.DASH.isPlayable)
        assertTrue(VideoKind.HLS.isPlayable)
        assertTrue(VideoKind.MP4.isPlayable)
    }
}

class CastSourceTest {
    @Test
    fun putsAnMp4CopyFirstAndNeverAnAdvert() {
        val chosen = VideoLink(URI("https://x.com/movie.m3u8"), VideoKind.HLS, fromPlayer = true)
        val mp4 = VideoLink(URI("https://x.com/movie.mp4"), VideoKind.MP4, fromPlayer = false)
        val ad = VideoLink(URI("https://x.com/ad.mp4"), VideoKind.MP4, fromPlayer = false)
        val candidates = listOf(
            Candidate(chosen, duration = 600.0, height = 1080.0),
            Candidate(mp4, duration = 598.0, height = 1080.0),
            Candidate(ad, duration = 8.0, height = 1080.0),
        )
        val order = CastSource.ordered(chosen, candidates)
        assertEquals(listOf(mp4, chosen), order)
    }

    @Test
    fun keepsTheChosenCopyFirstWhenNoMp4AlternativeExists() {
        val chosen = VideoLink(URI("https://x.com/movie.m3u8"), VideoKind.HLS, fromPlayer = true)
        val other = VideoLink(URI("https://x.com/other.m3u8"), VideoKind.HLS, fromPlayer = false)
        val candidates = listOf(
            Candidate(chosen, duration = 600.0, height = 1080.0),
            Candidate(other, duration = 600.0, height = 480.0),
        )
        assertEquals(chosen, CastSource.ordered(chosen, candidates).first())
    }

    @Test
    fun offersAtMostThreeCopies() {
        val chosen = VideoLink(URI("https://x.com/movie.m3u8"), VideoKind.HLS, fromPlayer = true)
        val extras = (1..5).map { VideoLink(URI("https://x.com/copy$it.mp4"), VideoKind.MP4, fromPlayer = false) }
        val candidates = listOf(Candidate(chosen, 600.0, 1080.0)) +
            extras.map { Candidate(it, 600.0, 1080.0) }
        assertEquals(3, CastSource.ordered(chosen, candidates).size)
    }
}
