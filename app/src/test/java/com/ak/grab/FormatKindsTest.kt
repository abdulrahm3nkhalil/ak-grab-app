package com.ak.grab

import com.ak.grab.database.models.Format
import com.ak.grab.util.FormatKinds
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FormatKindsTest {

    private fun format(container: String = "", vcodec: String = "", acodec: String = "") =
        Format(format_id = "0", container = container, vcodec = vcodec, acodec = acodec)

    @Test
    fun `a direct audio link with no codec names is audio`() {
        // what yt-dlp returns for http://host/tag-test.m4a: one format, nothing named
        val direct = format(container = "m4a")
        assertTrue(FormatKinds.isAudio(direct))
        assertFalse(FormatKinds.isVideo(direct))
    }

    @Test
    fun `a direct video link with no codec names is video`() {
        val direct = format(container = "mp4")
        assertTrue(FormatKinds.isVideo(direct))
        assertFalse(FormatKinds.isAudio(direct))
    }

    @Test
    fun `a format that names its codecs is placed by them, not the extension`() {
        val audio = format(container = "m4a", acodec = "aac", vcodec = "none")
        assertTrue(FormatKinds.isAudio(audio))
        assertFalse(FormatKinds.isVideo(audio))

        val video = format(container = "mp4", vcodec = "h264", acodec = "aac")
        assertTrue(FormatKinds.isVideo(video))
        assertFalse(FormatKinds.isAudio(video))
    }

    @Test
    fun `an explicit none on both sides is in neither list`() {
        val storyboard = format(container = "mhtml", vcodec = "none", acodec = "none")
        assertFalse(FormatKinds.isAudio(storyboard))
        assertFalse(FormatKinds.isVideo(storyboard))
    }

    @Test
    fun `the extension is read case and space blind`() {
        assertTrue(FormatKinds.isAudioContainer(" M4A "))
        assertTrue(FormatKinds.isAudioContainer("mp3"))
        assertFalse(FormatKinds.isAudioContainer("mp4"))
        assertFalse(FormatKinds.isAudioContainer(""))
        assertFalse(FormatKinds.isAudioContainer(null))
    }

    @Test
    fun `a card splits a direct audio link into the audio group only`() {
        val formats = listOf(format(container = "m4a"))
        assertEquals(1, formats.count { FormatKinds.isAudio(it) })
        assertEquals(0, formats.count { FormatKinds.isVideo(it) })
    }
}
