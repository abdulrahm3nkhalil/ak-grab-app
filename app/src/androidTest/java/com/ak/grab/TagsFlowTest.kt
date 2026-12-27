package com.ak.grab

import android.content.ContentUris
import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.view.View
import android.widget.EditText
import androidx.preference.PreferenceManager
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.action.ViewActions.closeSoftKeyboard
import androidx.test.espresso.action.ViewActions.replaceText
import androidx.test.espresso.action.ViewActions.swipeDown
import androidx.test.espresso.action.ViewActions.swipeUp
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.espresso.matcher.ViewMatchers.withTagValue
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.hamcrest.CoreMatchers.allOf
import org.hamcrest.CoreMatchers.equalTo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The tags feature, end to end, on a device: a link goes in, the audio row is chosen, a tag is
 * typed on the Tags sheet, the download starts, and the tag is read back out of the file the app
 * wrote - not out of the app's own state.
 *
 * This replaces the adb text taps the shell harness used. Those had to find a sheet taller than the
 * screen by dumping the view hierarchy and swiping guessed coordinates, and every run that missed a
 * label cost a full emulator boot. Here a view is found by its id or by the tag this app puts on it,
 * and a failure names the assertion that failed.
 *
 * The link is served by the job on the host at 10.0.2.2; pass another with
 * -e url http://10.0.2.2:PORT/name.m4a.
 */
@RunWith(AndroidJUnit4::class)
class TagsFlowTest {

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext

    private val url = InstrumentationRegistry.getArguments().getString("url")
        ?: "http://10.0.2.2:8766/tag-test.m4a"

    private val album = "Tag Album"
    private val track = "3"
    private val year = "1999"

    @Before
    fun setUp() {
        // the welcome flow asks for permissions on a fresh install; the job grants what the app
        // needs with pm grant, and this marks the flow as walked so the home screen is what starts
        PreferenceManager.getDefaultSharedPreferences(context)
            .edit().putBoolean("welcome_completed", true).commit()
        shell("rm -rf '/sdcard/Music/AK Grab'")
        // the engine line this waits for below must be this run's, not one from an earlier install
        shell("logcat -c")
    }

    @Test
    fun aTypedTagIsInsideTheDownloadedFile() {
        ActivityScenario.launch(MainActivity::class.java).use {
            waitFor("the home screen") {
                onView(withId(R.id.home_link_input)).check(matches(isDisplayed()))
            }
            // A fresh install copies the yt-dlp zip out of the APK on the first launch, and a
            // download started during that copy dies on a half-written zip. The app logs the engine
            // version once it answers, so the link is only pasted after that line exists.
            waitForEngine()
            onView(withId(R.id.home_link_input)).perform(replaceText(url), closeSoftKeyboard())
            openCard()
            // an audio download is what carries album and track; the row's label is the engine's
            onView(withText("audio only")).inRoot(isDialog()).perform(click())

            onView(withText("More options")).inRoot(isDialog()).perform(click())
            waitFor("More options") {
                onView(withId(R.id.mo_rows)).inRoot(isDialog()).check(matches(isDisplayed()))
            }
            onView(withText("Tags")).inRoot(isDialog()).perform(click())

            waitFor("the Tags sheet") {
                onView(withId(R.id.metadata_fields)).inRoot(isDialog()).check(matches(isDisplayed()))
            }
            typeTag("album", album)
            typeTag("track", track)
            typeTag("date", year)

            // the header scrolls with the fields, so it is brought back before Save is pressed
            scrollTo(withId(R.id.metadata_done), down = true)
            onView(withId(R.id.metadata_done)).inRoot(isDialog()).perform(click())

            waitFor("Start download") {
                onView(withId(R.id.mo_start_download)).inRoot(isDialog()).check(matches(isDisplayed()))
            }
            onView(withId(R.id.mo_start_download)).inRoot(isDialog()).perform(click())

            val file = waitForAudio(7 * 60_000)
            val tags = tagsOf(file)
            assertEquals("album in the file", album, tags["album"])
            assertTrue(
                "track in the file, was ${tags["track"]}",
                tags["track"].orEmpty().startsWith(track)
            )
            assertTrue("year in the file, was ${tags["year"]}", tags["year"].orEmpty().contains(year))
        }
    }

    /** Types into the field the dialog tagged with this key, scrolling the sheet until it is up. */
    private fun typeTag(key: String, value: String) {
        val field = allOf(withTagValue(equalTo(key as Any)), isAssignableFrom(EditText::class.java))
        scrollTo(field, down = false)
        onView(field).inRoot(isDialog()).perform(click(), replaceText(value), closeSoftKeyboard())
    }

    /**
     * Swipes the sheet's own scroll view until the view is on screen. The sheet is a NestedScrollView
     * and Espresso's scrollTo() only understands ScrollView, so the swipe is the honest action here.
     */
    private fun scrollTo(target: org.hamcrest.Matcher<View>, down: Boolean) {
        repeat(8) {
            try {
                onView(target).inRoot(isDialog()).check(matches(isDisplayed()))
                return
            } catch (notYet: Throwable) {
                onView(withId(R.id.metadata_scroll)).inRoot(isDialog())
                    .perform(if (down) swipeDown() else swipeUp())
                Thread.sleep(300)
            }
        }
        onView(target).inRoot(isDialog()).check(matches(isDisplayed()))
    }

    private fun waitFor(what: String, timeoutMs: Long = 60_000, block: () -> Unit) {
        val deadline = System.currentTimeMillis() + timeoutMs
        var last: Throwable? = null
        while (System.currentTimeMillis() < deadline) {
            try {
                block()
                return
            } catch (notYet: Throwable) {
                last = notYet
                Thread.sleep(300)
            }
        }
        throw AssertionError("waited ${timeoutMs / 1000}s for $what and it never came", last)
    }

    /** The file the app wrote, found where the app publishes it. */
    private fun waitForAudio(timeoutMs: Long): Uri {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            newestAudio()?.let { return it }
            Thread.sleep(1000)
        }
        throw AssertionError("no audio landed in Music/AK Grab within ${timeoutMs / 1000}s")
    }

    private fun newestAudio(): Uri? {
        val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(MediaStore.Audio.Media._ID)
        val selection = "${MediaStore.Audio.Media.RELATIVE_PATH} LIKE ?"
        context.contentResolver.query(
            collection, projection, selection, arrayOf("Music/AK Grab%"),
            "${MediaStore.Audio.Media.DATE_ADDED} DESC"
        )?.use { cursor ->
            if (cursor.moveToFirst()) return ContentUris.withAppendedId(collection, cursor.getLong(0))
        }
        return null
    }

    private fun tagsOf(file: Uri): Map<String, String> {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(context, file)
            fun read(key: Int) = retriever.extractMetadata(key).orEmpty()
            return mapOf(
                "album" to read(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                "track" to read(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER),
                "year" to (read(MediaMetadataRetriever.METADATA_KEY_YEAR)
                    .ifEmpty { read(MediaMetadataRetriever.METADATA_KEY_DATE) })
            )
        } finally {
            retriever.release()
        }
    }

    private fun shell(command: String) {
        instrumentation.uiAutomation.executeShellCommand(command).use { descriptor ->
            ParcelFileDescriptor.AutoCloseInputStream(descriptor).readBytes()
        }
    }
    /**
     * Waits for the engine to answer once, by the line the app itself logs when it does. This is the
     * app's own readiness signal, not a sleep: on a cold install the copy takes tens of seconds and
     * on a warm one it is already done.
     */
    private fun waitForEngine(timeoutMs: Long = 180_000) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            val log = shellText("logcat -d -s AKGrabEngine:I '*:S'")
            if (log.contains("AKGRAB_ENGINE_VERSION=")) return
            Thread.sleep(1000)
        }
        throw AssertionError("the engine never reported a version within ${timeoutMs / 1000}s")
    }

    /**
     * Presses DOWNLOAD and waits for the card. If it does not come, the app is showing the engine's
     * own error dialog - dismiss it and ask once more, because a first launch can still be finishing
     * the engine copy under a link that arrived too early.
     */
    private fun openCard() {
        onView(withId(R.id.home_download_button)).perform(click())
        if (waitForCard(120_000)) return
        Espresso.pressBack()
        Thread.sleep(1_000)
        onView(withId(R.id.home_download_button)).perform(click())
        if (waitForCard(180_000)) return
        throw AssertionError("the card never came, even on the second press of DOWNLOAD")
    }

    private fun waitForCard(timeoutMs: Long): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            try {
                onView(withText("More options")).inRoot(isDialog()).check(matches(isDisplayed()))
                return true
            } catch (notYet: Throwable) {
                Thread.sleep(300)
            }
        }
        return false
    }

    private fun shellText(command: String): String =
        String(
            shellBytes(command),
            Charsets.UTF_8
        )

    private fun shellBytes(command: String): ByteArray =
        instrumentation.uiAutomation.executeShellCommand(command).use { descriptor ->
            ParcelFileDescriptor.AutoCloseInputStream(descriptor).readBytes()
        }

}
