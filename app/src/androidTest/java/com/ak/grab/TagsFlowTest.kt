package com.ak.grab

import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import androidx.preference.PreferenceManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The tags feature, end to end, on a device: a link goes in, the audio row is chosen, the Tags sheet
 * is opened from More options, one tag is typed, the download starts, and that tag is read back out
 * of the file the app wrote - not out of the app's own state.
 *
 * UiAutomator, not Espresso. This screen stacks two bottom sheets, and Espresso's roots made the
 * matcher look in the wrong dialog twice in a row while the dump showed the view it wanted.
 * UiAutomator searches every window and takes the top match, which is the sheet a person is looking
 * at. It finds views by resource id wherever the app gives one.
 *
 * One tag, deliberately. Album is the first field on the sheet, so it is on screen without any
 * scrolling; the sheet is taller than this emulator and every attempt to reach a lower field lost
 * the header or the sheet on the way. The other fields' mapping is covered by the unit tests, and
 * the arguments they build were proven against real yt-dlp; what a device has to prove is that a
 * value typed here reaches the file.
 *
 * The link is served by the job on the host at 10.0.2.2; pass another with -e url http://host/name.m4a.
 */
@RunWith(AndroidJUnit4::class)
class TagsFlowTest {

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context = instrumentation.targetContext
    private val device: UiDevice = UiDevice.getInstance(instrumentation)
    private val pkg = "com.ak.grab"

    private val url = InstrumentationRegistry.getArguments().getString("url")
        ?: "http://10.0.2.2:8766/tag-test.m4a"

    private val album = "Tag Album"

    private val audioExtensions =
        setOf("m4a", "mp3", "opus", "webm", "ogg", "oga", "flac", "aac", "wav")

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
        context.startActivity(
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        must(By.res(pkg, "home_link_input"), "the home screen")

        // A fresh install copies the yt-dlp zip out of the APK on the first launch, and a download
        // started during that copy dies on a half-written zip. The app logs the engine version once
        // it answers, so the link is only pasted after that line exists.
        waitForEngine()

        must(By.res(pkg, "home_link_input"), "the link field").text = url
        openCard()

        // an audio download is what carries album; the row's label is the engine's format note
        must(By.textContains("audio only"), "the audio row").click()

        openTagsSheet()
        typeAlbum(album)
        // Save is in the sheet's header, which is at the top of an unscrolled sheet
        must(By.res(pkg, "metadata_done"), "Save tags").click()

        must(By.res(pkg, "mo_start_download"), "Start download", 60_000).click()

        val file = waitForAudio(7 * 60_000)
        assertEquals("album in the file", album, tagsOf(file)["album"])
    }

    /**
     * Fill from the link asks the engine for the fields this sheet reads and writes the answers into
     * the fields nobody has typed in.
     *
     * No download and no MediaStore in this one: what it asserts is the sheet's own state right
     * after the press, which is what a person sees. The download half of the feature is the other
     * test's job, and it fails on a step this test never reaches.
     *
     * An empty field reports its hint as its text, so "filled" cannot be judged against empty: the
     * whole list of texts is recorded when the sheet opens and a fill is a list that differs from
     * it. The first run of this test asserted against empty and failed on a sheet nobody had
     * touched yet.
     */
    @Test
    fun fillFromTheLinkPrefillsAnEmptyField() {
        context.startActivity(
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        must(By.res(pkg, "home_link_input"), "the home screen")
        waitForEngine()

        must(By.res(pkg, "home_link_input"), "the link field").text = url
        openCard()

        // an audio download is what carries album; the row's label is the engine's format note
        must(By.textContains("audio only"), "the audio row").click()

        openTagsSheet()

        val before = fieldTexts()
        // Fill sits under the fields, so on this emulator it starts below the fold
        scrollSheetTo(By.res(pkg, "metadata_autofill"), "Fill from the link").click()

        val after = waitForFieldChange(before, 180_000)
        assertTrue(
            "Fill from the link left every field as it was (before: $before, after: $after)",
            after != before
        )

        // the engine's answer is in before the sheet is left: the next test must not start while
        // the engine is still answering this one, which is what took it down on the probe run
        device.wait(Until.findObject(By.res(pkg, "metadata_autofill")), 10_000)
        leaveTheSheet()
    }

    /**
     * Opens the Tags sheet from More options and refuses to continue until the sheet is really up:
     * the fields container, the scroll view and Save, all three, in one pass.
     */
    private fun openTagsSheet() {
        must(By.textContains("More options"), "the More options row").click()
        repeat(2) {
            must(By.text("Tags"), "the Tags row").click()
            if (tagsSheetIsUp(20_000)) return
        }
        throw AssertionError("the Tags sheet never stayed open after two presses of its row")
    }

    private fun tagsSheetIsUp(timeoutMs: Long): Boolean {
        if (device.wait(Until.findObject(By.res(pkg, "metadata_fields")), timeoutMs) == null) return false
        return device.findObject(By.res(pkg, "metadata_scroll")) != null &&
            device.findObject(By.res(pkg, "metadata_done")) != null
    }

    /** Album is the first field the sheet draws, and the only one this test needs. */
    private fun typeAlbum(value: String) {
        val container = must(By.res(pkg, "metadata_fields"), "the tag fields")
        val fields = container.findObjects(By.clazz("android.widget.EditText"))
        val first = fields.firstOrNull() ?: throw AssertionError("the Tags sheet drew no fields")
        first.setText(value)
    }

    /**
     * Finds a view in the tags sheet, swiping the sheet up when it is not on the screen yet. The
     * sheet is taller than this emulator, so anything under the first five fields - Fill from the
     * link, and Save once the sheet is scrolled - has to be brought into view before it is pressed.
     */
    private fun scrollSheetTo(selector: BySelector, what: String, attempts: Int = 4): UiObject2 {
        device.wait(Until.findObject(selector), 2_000)?.let { return it }
        val sheet = must(By.res(pkg, "metadata_scroll"), "the tags sheet")
        repeat(attempts) {
            val bounds = sheet.visibleBounds
            device.swipe(bounds.centerX(), bounds.bottom - 40, bounds.centerX(), bounds.top + 40, 20)
            device.wait(Until.findObject(selector), 3_000)?.let { return it }
        }
        throw AssertionError("$what never came into view in the tags sheet")
    }

    /**
     * What the sheet's fields show right now, in the order the sheet draws them. A field with no
     * text of its own reports its hint here, so callers compare the whole list, not single values.
     */
    private fun fieldTexts(): List<String> {
        val container = device.findObject(By.res(pkg, "metadata_fields")) ?: return emptyList()
        return container.findObjects(By.clazz("android.widget.EditText"))
            .map { it.text?.toString()?.trim().orEmpty() }
    }

    /** Waits until a field shows something other than what it showed when the sheet opened. */
    private fun waitForFieldChange(before: List<String>, timeoutMs: Long): List<String> {
        val deadline = System.currentTimeMillis() + timeoutMs
        var latest = before
        while (System.currentTimeMillis() < deadline) {
            latest = fieldTexts()
            if (latest != before) return latest
            Thread.sleep(2_000)
        }
        return latest
    }

    /** Backs out of the sheet and the card, so the next test starts on the home screen. */
    private fun leaveTheSheet() {
        repeat(3) {
            if (device.findObject(By.res(pkg, "home_link_input")) != null) return
            device.pressBack()
            device.wait(Until.findObject(By.res(pkg, "home_link_input")), 5_000)
        }
    }

    /**
     * Waits for the engine to answer once, by the line the app itself logs when it does. This is the
     * app's own readiness signal, not a sleep.
     */
    private fun waitForEngine(timeoutMs: Long = 180_000) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (shellText("logcat -d -s AKGrabEngine:I '*:S'").contains("AKGRAB_ENGINE_VERSION=")) return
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
        must(By.res(pkg, "home_download_button"), "the DOWNLOAD button").click()
        if (device.wait(Until.findObject(By.textContains("More options")), 120_000) != null) return
        device.pressBack()
        Thread.sleep(1_000)
        must(By.res(pkg, "home_download_button"), "the DOWNLOAD button").click()
        if (device.wait(Until.findObject(By.textContains("More options")), 180_000) != null) return
        throw AssertionError("the card never came, even on the second press of DOWNLOAD")
    }

    private fun must(selector: BySelector, what: String, timeoutMs: Long = 30_000): UiObject2 {
        val found = device.wait(Until.findObject(selector), timeoutMs)
        return found ?: throw AssertionError("$what never appeared within ${timeoutMs / 1000}s")
    }

    /** The file the app wrote, found where the app publishes it. */
    private fun waitForAudio(timeoutMs: Long): Uri {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            newestAudioOnDisk()?.let { return it }
            newestAudio()?.let { return it }
            Thread.sleep(1000)
        }
        throw AssertionError("no audio landed in Music/AK Grab within ${timeoutMs / 1000}s")
    }

    /**
     * The same folder, read off the filesystem. The app writes the file itself; MediaStore only
     * learns about it from the media scanner, which can lag the write or never index this folder on
     * the emulator. That the file exists is the fact the assertion needs, so the folder is asked
     * first and MediaStore is the fallback.
     */
    private fun newestAudioOnDisk(): Uri? {
        val listing = shellText("ls -1t '/sdcard/Music/AK Grab' 2>/dev/null")
        val name = listing.lineSequence()
            .map { it.trim() }
            .firstOrNull { it.isNotEmpty() && it.substringAfterLast('.').lowercase() in audioExtensions }
            ?: return null
        return Uri.fromFile(File("/sdcard/Music/AK Grab/$name"))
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
            // a file:// uri from the folder listing is not a content uri; setDataSource(context, uri)
            // only understands content:// and would throw for this one
            if (file.scheme == "file") {
                retriever.setDataSource(file.path)
            } else {
                retriever.setDataSource(context, file)
            }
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
