package com.ak.grab

import com.ak.grab.database.enums.DownloadType
import com.ak.grab.database.enums.MetadataTag
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What a typed tag turns into on the yt-dlp command line. The forms here were checked against a real
 * yt-dlp (2026.10.21) and against the files it wrote, including a value with a colon, one with a
 * percent sign, one with a backslash, and clearing a tag.
 */
class MetadataTagTest {

    @Test
    fun a_plain_value_keeps_its_spaces_and_colons() {
        val arg = MetadataTag.setFieldArg("meta_album", "AC/DC: Live at Wembley")
        // the value is escaped for the splitter, then anchored so the regex captures it whole
        assertTrue(arg.startsWith(" AC/DC\\: Live at Wembley:"))
        assertTrue(arg.endsWith("^(?s) (?P<meta_album>.*)$"))
    }

    @Test
    fun a_percent_sign_is_doubled_because_the_left_side_is_a_format_string() {
        assertTrue(MetadataTag.setFieldArg("meta_comment", "100% live").startsWith(" 100%% live:"))
    }

    @Test
    fun a_trailing_backslash_cannot_escape_the_separator() {
        val arg = MetadataTag.setFieldArg("meta_composer", "back\\")
        assertTrue("a trailing backslash is dropped: $arg", arg.startsWith(" back:"))
    }

    @Test
    fun only_the_tags_of_the_type_are_written_and_in_a_stable_order() {
        val tags = mapOf(
            "album" to "My Album",
            "track" to "7",
            "show" to "A Show"
        )
        val audio = MetadataTag.parseMetadataArgs(tags, DownloadType.audio)
        assertEquals(2, audio.size)
        assertTrue(audio[0].contains("meta_album"))
        assertTrue(audio[1].contains("meta_track"))

        val video = MetadataTag.parseMetadataArgs(tags, DownloadType.video)
        assertEquals(1, video.size)
        assertTrue(video[0].contains("meta_show"))
    }

    @Test
    fun an_empty_value_clears_the_tag_and_a_missing_one_is_left_alone() {
        val cleared = MetadataTag.parseMetadataArgs(mapOf("album" to ""), DownloadType.audio)
        assertEquals(listOf(MetadataTag.disableArg("album")), cleared)
        assertEquals(emptyList<String>(), MetadataTag.parseMetadataArgs(emptyMap(), DownloadType.audio))
    }

    @Test
    fun only_edited_fields_are_applied() {
        val item = hashMapOf("album" to "Old", "genre" to "Rock")
        val changed = MetadataTag.applyEdits(
            listOf(item),
            mapOf("album" to "Old", "genre" to "Rock"),
            mapOf("album" to "New", "genre" to "Rock")
        )
        assertTrue(changed)
        assertEquals("New", item["album"])
        assertEquals("Rock", item["genre"])
    }

    @Test
    fun an_untouched_sheet_changes_nothing() {
        val item = hashMapOf("album" to "Old")
        val changed = MetadataTag.applyEdits(
            listOf(item),
            mapOf("album" to "Old"),
            mapOf("album" to "Old")
        )
        assertTrue(!changed)
        assertEquals("Old", item["album"])
    }

    @Test
    fun a_field_that_was_never_set_stays_out_of_the_file() {
        val item = hashMapOf("album" to "Old")
        // the sheet sends null for a field nobody typed in
        MetadataTag.applyEdits(listOf(item), mapOf("album" to "Old"), mapOf("album" to null))
        assertEquals(mapOf("album" to "Old"), item)
    }
}
