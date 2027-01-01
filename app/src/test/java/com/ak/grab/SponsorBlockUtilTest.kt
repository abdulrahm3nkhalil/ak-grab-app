package com.ak.grab

import com.ak.grab.util.extractors.SponsorBlockUtil
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The parts of the SponsorBlock preview that decide what a person is told: the prefix the service is
 * asked with, which video's segments come back out of an answer that carries many, and how much a
 * category would cut. No network here - the answer shape is copied from the live service.
 */
class SponsorBlockUtilTest {

    private val body = """
        [
          {"videoID":"aaaaaaaaaaa","segments":[{"category":"sponsor","segment":[1.0,5.0]}]},
          {"videoID":"dQw4w9WgXcQ","segments":[
             {"category":"sponsor","segment":[30.0,42.5]},
             {"category":"sponsor","segment":[100.0,110.0]},
             {"category":"intro","segment":[0.0,8.0]},
             {"category":"selfpromo","segment":[200.0,200.0]}
          ]},
          {"videoID":"bbbbbbbbbbb","segments":[]}
        ]
    """.trimIndent()

    @Test
    fun `the prefix is the first four hex characters of the id's sha256`() {
        // the value the live service is queried with for this id
        assertEquals("5f6b", SponsorBlockUtil.hashPrefix("dQw4w9WgXcQ"))
        assertEquals(4, SponsorBlockUtil.hashPrefix("anything").length)
    }

    @Test
    fun `the video id comes out of the shapes a person pastes`() {
        assertEquals("dQw4w9WgXcQ", SponsorBlockUtil.videoIdOf("https://www.youtube.com/watch?v=dQw4w9WgXcQ"))
        assertEquals("dQw4w9WgXcQ", SponsorBlockUtil.videoIdOf("https://youtu.be/dQw4w9WgXcQ?t=10"))
        assertEquals("dQw4w9WgXcQ", SponsorBlockUtil.videoIdOf("https://www.youtube.com/watch?list=PL1&v=dQw4w9WgXcQ"))
        assertEquals("dQw4w9WgXcQ", SponsorBlockUtil.videoIdOf("https://youtube.com/shorts/dQw4w9WgXcQ"))
        assertEquals("dQw4w9WgXcQ", SponsorBlockUtil.videoIdOf("https://music.youtube.com/watch?v=dQw4w9WgXcQ"))
    }

    @Test
    fun `a link that is not a youtube video has no id`() {
        assertEquals(null, SponsorBlockUtil.videoIdOf("https://example.com/video.mp4"))
        assertEquals(null, SponsorBlockUtil.videoIdOf("https://vimeo.com/12345"))
        assertEquals(null, SponsorBlockUtil.videoIdOf(""))
        assertEquals(null, SponsorBlockUtil.videoIdOf("https://www.youtube.com/watch?v=tooshort"))
    }

    @Test
    fun `only this video's segments come back`() {
        val segments = SponsorBlockUtil.parse(body, "dQw4w9WgXcQ")
        // three, not four: the fourth entry runs 200 to 200 and is not a cut
        assertEquals(3, segments.size)
        assertTrue(segments.all { it.category != "" })
        // sorted by where they start, so a sheet can read them down the timeline
        assertEquals(listOf(0.0, 30.0, 100.0), segments.map { it.startSec })
    }

    @Test
    fun `a video that is not in the answer has no segments`() {
        assertTrue(SponsorBlockUtil.parse(body, "ccccccccccc").isEmpty())
        assertTrue(SponsorBlockUtil.parse(null, "dQw4w9WgXcQ").isEmpty())
        assertTrue(SponsorBlockUtil.parse("not json", "dQw4w9WgXcQ").isEmpty())
    }

    @Test
    fun `a segment that ends before it starts is dropped`() {
        val segments = SponsorBlockUtil.parse(body, "dQw4w9WgXcQ")
        // selfpromo runs 200 to 200, which is not a cut
        assertTrue(segments.none { it.category == "selfpromo" })
    }

    @Test
    fun `the summary counts the cuts and adds up their length`() {
        val segments = SponsorBlockUtil.parse(body, "dQw4w9WgXcQ")
        val summary = SponsorBlockUtil.summarize(segments, listOf("sponsor", "intro", "selfpromo"))
        assertEquals(2, summary["sponsor"]!!.cuts)
        assertEquals(22.5, summary["sponsor"]!!.seconds, 0.001)
        assertEquals(1, summary["intro"]!!.cuts)
        assertEquals(8.0, summary["intro"]!!.seconds, 0.001)
        assertEquals(null, summary["selfpromo"])
    }

    @Test
    fun `only the categories the person chose are summarised`() {
        val segments = SponsorBlockUtil.parse(body, "dQw4w9WgXcQ")
        val summary = SponsorBlockUtil.summarize(segments, listOf("sponsor"))
        assertEquals(setOf("sponsor"), summary.keys)
    }

    @Test
    fun `a length reads as minutes and seconds`() {
        assertEquals("0:08", SponsorBlockUtil.durationLabel(8.0))
        assertEquals("1:12", SponsorBlockUtil.durationLabel(72.0))
        assertEquals("0:00", SponsorBlockUtil.durationLabel(-5.0))
        assertEquals("12:00", SponsorBlockUtil.durationLabel(720.0))
    }
}
