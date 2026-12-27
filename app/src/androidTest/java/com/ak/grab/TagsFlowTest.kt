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
import androidx.test.espresso.Root
import androidx.test.espresso.ViewInteraction
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.action.ViewActions.closeSoftKeyboard
import androidx.test.espresso.action.ViewActions.replaceText
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.espresso.matcher.ViewMatchers.withTagValue
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.hamcrest.BaseMatcher
import org.hamcrest.CoreMatchers.allOf
import org.hamcrest.Description
import org.hamcrest.Matcher
import org.hamcrest.CoreMatchers.equalTo
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The tags feature, end to end, on a device: a link goes in, the audio row is chosen, the Tags sheet
 * is opened from More options, one tag is typed, the download starts, and that tag is read back out
 * of the file the app wrote - not out of the app's own state.
 *
 * One tag, deliberately. Album is the first field on the sheet, so it is on screen without any
 * scrolling; the sheet is taller than this emulator, and every attempt to scroll to a lower field
 * lost the header or the sheet itself on the way. The mapping of the other fields is covered by the
 * unit tests, and the arguments they build were proven against real yt-dlp; what needs a device is
 * that a value typed here reaches the file.
 *
 * The link is served by the job on the host at 10.0.2.2; pass another with -e url http://host/name.m4a.
 */
@RunWith(AndroidJUnit4::class)
class TagsFlowTest {

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext

    private val url = InstrumentationRegistry.getArguments().getString("url")
        ?: "http://10.0.2.2:8766/tag-test.m4a"

    private val album = "Tag Album"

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

            // an audio download is what carries album; the row's label is the engine's format note
            clickInSheet(withText("audio only"))

            openTagsSheet()
            typeTag("album", album)
            // the header holds Save and sits at the top of the sheet, which has not been scrolled
            clickInSheet(withId(R.id.metadata_done))

            waitFor("Start download") { checkInSheet(withId(R.id.mo_start_download)) }
            clickInSheet(withId(R.id.mo_start_download))

            val file = waitForAudio(7 * 60_000)
            val tags = tagsOf(file)
            assertEquals("album in the file", album, tags["album"])
        }
    }

    /**
     * Opens the Tags sheet from More options and refuses to continue until the sheet is really up.
     *
     * The run before this one waited for the sheet, saw it, and then found it gone when it went to
     * use it - so the wait now checks the three views the work needs in one pass, and the row is
     * pressed a second time if the sheet did not stay.
     */
    private fun openTagsSheet() {
        waitFor("More options") { checkInSheet(withId(R.id.mo_rows)) }
        repeat(2) {
            clickInSheet(withText("Tags"))
            if (waitForTagsSheet(20_000)) return
        }
        throw AssertionError("the Tags sheet never stayed open after two presses of its row")
    }

    private fun waitForTagsSheet(timeoutMs: Long): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            try {
                checkInSheet(withId(R.id.metadata_fields))
                checkInSheet(withId(R.id.metadata_scroll))
                checkInSheet(withId(R.id.metadata_done))
                return true
            } catch (notYet: Throwable) {
                Thread.sleep(300)
            }
        }
        return false
    }


    /**
     * The sheet on top is the dialog that has the focus. `isDialog()` matches every dialog window,
     * and with the card and More options stacked it resolves to the wrong one - which is how a run
     * reported "no views matching More options" while the dump it printed was full of that sheet.
     */
    private val focusedSheet: Matcher<Root> = object : BaseMatcher<Root>() {
        override fun matches(item: Any?): Boolean {
            val root = item as? Root ?: return false
            // isDialog() is a matcher over roots rather than a property of one, and a root reports
            // its focus through its decor view - the two fields the first version of this read do
            // not exist on Root, which is what stopped the test compiling.
            return isDialog().matches(root) && root.decorView.hasWindowFocus()
        }

        override fun describeTo(description: Description) {
            description.appendText("the sheet that has focus")
        }
    }

    private fun inSheet(matcher: Matcher<View>): ViewInteraction = onView(matcher).inRoot(focusedSheet)

    private fun checkInSheet(matcher: Matcher<View>) {
        try {
            inSheet(matcher).check(matches(isDisplayed()))
        } catch (notInFocus: Throwable) {
            // a sheet that is up but does not report focus still has to be found
            onView(matcher).inRoot(isDialog()).check(matches(isDisplayed()))
        }
    }

    private fun clickInSheet(matcher: Matcher<View>) {
        try {
            inSheet(matcher).perform(click())
        } catch (notInFocus: Throwable) {
            onView(matcher).inRoot(isDialog()).perform(click())
        }
    }

    /** Types into the field the dialog tagged with this key. */
    private fun typeTag(key: String, value: String) {
        val field = allOf(withTagValue(equalTo(key as Any)), isAssignableFrom(EditText::class.java))
        inSheet(field).perform(click(), replaceText(value), closeSoftKeyboard())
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
                checkInSheet(withText("More options"))
                return true
            } catch (notYet: Throwable) {
                Thread.sleep(300)
            }
        }
        return false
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

    private fun shellText(command: String): String = String(shellBytes(command), Charsets.UTF_8)

    private fun shellBytes(command: String): ByteArray =
        instrumentation.uiAutomation.executeShellCommand(command).use { descriptor ->
            ParcelFileDescriptor.AutoCloseInputStream(descriptor).readBytes()
        }

    private fun shell(command: String) {
        shellBytes(command)
    }
}
