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
    fun `a long caption that gave something up is capped`() {
        // the cap applies to a caption that was actually cut: the engagement line goes and what is
        // left is still too long for a file name. A plain 200-character string is a title, not a
        // caption, and the test below this one pins that it keeps its name.
        val long = "1,234 likes | " + "a".repeat(200)
        val cleaned = AkCaption.clean(long)
        assertEquals(80, cleaned!!.length)
    }

    @Test
    fun `a long ordinary title keeps its name`() {
        // the cap is for captions. A real title that happens to be long was being cut to 80 and the
        // file landed under a different name than the one the app had always given it.
        val long = "This_is_a_long_video_title_that_will_not_fit_on_one_line_in_the_notification_card_1080p_h264"
        assertEquals(long, AkCaption.clean(long))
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
