package com.ak.grab

import com.ak.grab.util.extractors.LrcRedUtil
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The two pure parts of the second lyrics source: what counts as the same song, and what a TTML file
 * turns into. No network here on purpose - the matching is what decides whether a person sees their
 * own song's lyrics or somebody else's, and that decision should be readable in a test rather than
 * only in a live request.
 */
class LrcRedUtilTest {

    @Test
    fun `the same title in different punctuation is the same song`() {
        assertTrue(LrcRedUtil.titleAgrees("Creep", "Creep"))
        assertTrue(LrcRedUtil.titleAgrees("creep", "Creep"))
        assertTrue(LrcRedUtil.titleAgrees("Don't Stop Me Now", "Dont Stop Me Now"))
        assertTrue(LrcRedUtil.titleAgrees("Creep (Acoustic)", "Creep"))
        assertTrue(LrcRedUtil.titleAgrees("Creep", "Creep - Remastered"))
    }

    @Test
    fun `a different song by the same artist is not a match`() {
        // the live service answered this one with a different track of his of the same length
        assertFalse(LrcRedUtil.titleAgrees("Tamally Maak", "We Heya Amla Eih"))
        assertFalse(LrcRedUtil.titleAgrees("Creep", "High and Dry"))
        assertFalse(LrcRedUtil.titleAgrees("", "Creep"))
        assertFalse(LrcRedUtil.titleAgrees("Creep", ""))
    }

    @Test
    fun `a shared word is not a match`() {
        assertFalse(LrcRedUtil.titleAgrees("Creep", "Creepin"))
        assertFalse(LrcRedUtil.titleAgrees("Love", "Love Story"))
    }

    @Test
    fun `ttml becomes timed lines`() {
        val ttml = """
            <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
            <p begin="0:21.123" end="0:22.235"><span>When</span> <span>you</span> were here</p>
            <p begin="1:04.5" end="1:06.000">And I <span>ran</span></p>
            </div></body></tt>
        """.trimIndent()
        val lines = LrcRedUtil.parseTtml(ttml)
        assertEquals(2, lines.size)
        assertEquals(21123L, lines[0].timeMs)
        assertEquals("When you were here", lines[0].text)
        assertEquals(64500L, lines[1].timeMs)
        assertEquals("And I ran", lines[1].text)
    }

    @Test
    fun `a ttml file with no timing carries no lines`() {
        assertTrue(LrcRedUtil.parseTtml("<tt><body><div>no timing at all</div></body></tt>").isEmpty())
        assertTrue(LrcRedUtil.parseTtml(null).isEmpty())
        assertTrue(LrcRedUtil.parseTtml("").isEmpty())
    }

    @Test
    fun `lines come back in the order they are sung`() {
        val ttml = """
            <tt><body><div>
            <p begin="1:00.000">second</p>
            <p begin="0:10.000">first</p>
            </div></body></tt>
        """.trimIndent()
        val lines = LrcRedUtil.parseTtml(ttml)
        assertEquals(listOf("first", "second"), lines.map { it.text })
    }
}
