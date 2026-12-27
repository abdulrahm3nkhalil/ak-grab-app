package com.ak.grab

import com.ak.grab.util.AkPublish
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Whether a download may call itself finished. The decision is a pure function so it is checked here,
 * on every build, without an emulator.
 */
class AkPublishTest {

    @Test
    fun nothing_staged_is_not_a_publish_failure() {
        // a subtitle-only run, or an item already in the download archive: nothing to publish
        assertTrue(!AkPublish.refused(emptyList(), emptyList()))
    }

    @Test
    fun staged_but_nothing_published_is_a_failure() {
        // the file downloaded and the media library took none of it: this is the silent failure
        assertTrue(AkPublish.refused(listOf("/data/cache/1/video.mp4"), emptyList()))
    }

    @Test
    fun what_was_published_is_what_gets_reported() {
        val published = listOf("content://media/external/video/media/42")
        assertTrue(!AkPublish.refused(listOf("/data/cache/1/video.mp4"), published))
    }
}
