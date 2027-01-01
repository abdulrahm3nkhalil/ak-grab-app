package com.ak.grab

import com.ak.grab.util.AkError
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What a failed link says. The report that produced this: a Facebook link failed on a friend's phone
 * and the screen showed engine output he could not repeat back.
 */
class AkErrorTest {

    @Test
    fun `a private video says it is private`() {
        val raw = "ERROR: [facebook] 12345: Private video. Sign in if you've been granted access"
        assertTrue(AkError.human(raw).contains("private", ignoreCase = true))
    }

    @Test
    fun `a login wall says it needs a sign-in`() {
        val raw = "ERROR: [youtube] dQw4w9WgXcQ: Sign in to confirm you're not a bot. Use --cookies"
        assertTrue(AkError.human(raw).contains("sign-in", ignoreCase = true))
    }

    @Test
    fun `an unsupported link says it is not a video`() {
        val raw = "ERROR: Unsupported URL: https://example.com/page"
        assertTrue(AkError.human(raw).contains("not a video", ignoreCase = true))
    }

    @Test
    fun `a geo block says so`() {
        val raw = "ERROR: [youtube] abc: The uploader has not made this video available in your country"
        assertTrue(AkError.human(raw).contains("country", ignoreCase = true))
    }

    @Test
    fun `nothing recognised is one line, never a traceback`() {
        val raw = "Traceback (most recent call last):\n  File \"yt_dlp\\__init__.py\", line 1\nERROR: something odd happened\n  at frame"
        val human = AkError.human(raw)
        assertEquals("The link could not be read: Traceback (most recent call last):", human)
        assertFalse(human.contains("\n"))
    }

    @Test
    fun `an empty message still says what happened`() {
        assertEquals("The link could not be read. Nothing was downloaded.", AkError.human(null))
        assertEquals("The download could not start. Nothing was saved.", AkError.human("", "download"))
    }
}
