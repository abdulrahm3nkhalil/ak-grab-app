package com.ak.grab

import com.ak.grab.database.models.Format
import com.ak.grab.util.DirectMediaUtil
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The direct-link audio row: when it is added, and when the panel must be left alone. The rule that
 * matters is the narrow one - a catalogue of many formats is the extractor's business, and a page is
 * not a file.
 */
class DirectMediaUtilTest {

    private fun media() = Format(
        format_id = "0", container = "mp4", vcodec = "h264", acodec = "aac",
        filesize = 1234, format_note = "360p", url = "https://example.test/v.mp4"
    )

    @Test
    fun oneDirectFileGetsOneAudioRow() {
        val out = DirectMediaUtil.audioRowFor("https://example.test/v.mp4", listOf(media()))
        assertEquals(2, out.size)
        val row = out.last()
        assertEquals(DirectMediaUtil.AUDIO_ROW_ID, row.format_id)
        assertEquals("audio", row.format_note)
        assertEquals("none", row.vcodec)
        assertEquals("aac", row.acodec)
        assertEquals("m4a", row.container)
        assertEquals(1234L, row.filesize)
    }

    @Test
    fun aPageIsNotAFile() {
        assertFalse(DirectMediaUtil.isDirectMediaFile("https://example.test/watch?v=abc"))
        assertFalse(DirectMediaUtil.isDirectMediaFile("https://example.test/"))
        assertFalse(DirectMediaUtil.isDirectMediaFile(null))
        assertTrue(DirectMediaUtil.isDirectMediaFile("https://example.test/v.mp4?sig=1"))
        assertEquals(1, DirectMediaUtil.audioRowFor("https://example.test/watch?v=abc", listOf(media())).size)
    }

    @Test
    fun aCatalogueIsLeftAlone() {
        val second = media().copy(format_id = "1", vcodec = "none", format_note = "audio")
        assertEquals(2, DirectMediaUtil.audioRowFor("https://example.test/v.mp4", listOf(media(), second)).size)
    }

    @Test
    fun aFileWithoutOneOfTheCodecsGetsNoRow() {
        val videoOnly = media().copy(acodec = "none")
        assertEquals(1, DirectMediaUtil.audioRowFor("https://example.test/v.mp4", listOf(videoOnly)).size)
        val audioOnly = media().copy(vcodec = "none")
        assertEquals(1, DirectMediaUtil.audioRowFor("https://example.test/v.mp4", listOf(audioOnly)).size)
    }

    @Test
    fun theRowIsNotAddedTwice() {
        val once = DirectMediaUtil.audioRowFor("https://example.test/v.mp4", listOf(media()))
        val twice = DirectMediaUtil.audioRowFor("https://example.test/v.mp4", once)
        assertEquals(2, twice.size)
    }
}
