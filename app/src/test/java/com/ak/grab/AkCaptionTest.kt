package com.ak.grab

import com.ak.grab.util.AkCaption
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The caption rule, on the strings that produced it: two real TikTok notifications read
 * "4.2K views · 688 reactions | ..." and "#foryoupage #viral #الجزائر" as the name of the file.
 */
class AkCaptionTest {

    @Test
    fun `the engagement line and the hashtags come off`() {
        assertEquals(
            "sunset over the Nile",
            AkCaption.clean("4.2K views · 688 reactions | sunset over the Nile #foryoupage #viral")
        )
    }

    @Test
    fun `a caption that is only hashtags falls back to the platform and the id`() {
        assertEquals("tiktok 7312345", AkCaption.clean("#foryoupage #viral #الجزائر", "tiktok", "7312345"))
    }

    @Test
    fun `a count on its own is still an engagement line`() {
        assertEquals("cat playing piano", AkCaption.clean("1,234 likes | cat playing piano"))
    }

    @Test
    fun `an ordinary title is untouched`() {
        assertEquals("Live at Wembley (2008)", AkCaption.clean("Live at Wembley (2008)"))
        assertEquals("Some Video", AkCaption.clean("  Some Video  "))
    }

    @Test
    fun `a long caption is capped`() {
        val long = "a".repeat(200)
        val cleaned = AkCaption.clean(long)
        assertEquals(80, cleaned!!.length)
    }

    @Test
    fun `nothing in gives nothing out`() {
        assertNull(AkCaption.clean(""))
        assertNull(AkCaption.clean(null))
    }

    @Test
    fun `the info json is corrected where the file name is read from`() {
        val raw = """{"id": "7312345", "extractor_key": "TikTok", "title": "4.2K views · 688 reactions | sunset #fyp"}"""
        val cleaned = AkCaption.cleanInfoJson(raw)
        assertTrue(cleaned != null && cleaned.contains("\"title\": \"sunset\""))
    }
}
