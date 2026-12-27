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
    fun `a direct audio link is audio`() {
        // exactly what the engine returns for http://host/tag-test.m4a:
        // {"ext": "m4a", "vcodec": "none", "acodec": null}
        val direct = format(container = "m4a", vcodec = "none")
        assertTrue(FormatKinds.isAudio(direct))
        assertFalse(FormatKinds.isVideo(direct))
    }

    @Test
    fun `a direct video link is video`() {
        // {"ext": "mp4", "vcodec": null, "acodec": null}
        val direct = format(container = "mp4")
        assertTrue(FormatKinds.isVideo(direct))
        assertFalse(FormatKinds.isAudio(direct))
    }

    @Test
    fun `a named audio codec with no video is audio`() {
        val audio = format(container = "webm", acodec = "opus", vcodec = "none")
        assertTrue(FormatKinds.isAudio(audio))
        assertFalse(FormatKinds.isVideo(audio))

        val unnamedVideo = format(container = "m4a", acodec = "aac")
        assertTrue(FormatKinds.isAudio(unnamedVideo))
        assertFalse(FormatKinds.isVideo(unnamedVideo))
    }

    @Test
    fun `a format that carries both is video`() {
        val muxed = format(container = "mp4", vcodec = "h264", acodec = "aac")
        assertTrue(FormatKinds.isVideo(muxed))
        assertFalse(FormatKinds.isAudio(muxed))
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
    fun `a direct audio link fills the audio group and leaves the video group empty`() {
        val formats = listOf(format(container = "m4a", vcodec = "none"))
        assertEquals(1, formats.count { FormatKinds.isAudio(it) })
        assertEquals(0, formats.count { FormatKinds.isVideo(it) })
    }
}
