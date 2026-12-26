package com.ak.grab.util

import android.content.Context
import android.util.Log
import java.io.File

/**
 * Leftover staged files are swept on launch.
 *
 * A download is written into the app's own staging folder and published into MediaStore from there,
 * and the staged copy is deleted on success. When a publish refuses the file - a gif asked for the
 * video folder, an image refused under Movies - the staged copy stays behind, and until now nothing
 * ever removed it. Those files are the app's largest hidden cost: a few failed downloads can be
 * gigabytes of storage nobody can see, in a folder nobody can reach without root.
 *
 * The rule is age, not a list: anything staged and untouched for a day cannot belong to a download
 * that is still running, so it goes. A download that takes longer than a day is possible in theory
 * and would be swept; the file would then be re-fetched, which is a cheaper failure than a phone
 * with no space left.
 *
 * The line it logs is the proof: `AKCLEAN removed=<files> failed=<files> bytes=<bytes>`. A sweep
 * that removes nothing logs the zero, and a delete the file system refused is counted separately,
 * so a run can tell "nothing to do" from "never ran" from "not allowed to".
 */
object AkCleanup {

    private const val TAG = "AKCLEAN"

    /** A day: older than this cannot be a download in flight. */
    private const val STALE_MS = 24L * 60L * 60L * 1000L

    /**
     * A yt-dlp .part file is the half-finished download a resume continues from, and it sits in the
     * same staging folder as the files this sweep removes. The sweep runs in App.onCreate, before
     * AkResume, so a one-day rule would delete the part file first and a download paused for a day
     * would silently restart from nothing. Parts get a week; after that nobody is coming back for it.
     */
    private const val STALE_PART_MS = 7L * 24L * 60L * 60L * 1000L

    private val STAGING_TYPES = listOf("video", "audio", "other")

    /**
     * Writes a stale staged file as the app, for a run that needs to prove the sweep removes one.
     *
     * A file planted by `adb shell` cannot do that job: the shell user owns it, the app's delete is
     * refused, and the run then reports the app as not sweeping when the truth is that the file was
     * never the app's. This writes the file with the app's own hands, dated two days back, and the
     * next launch's sweep is then a real test.
     */
    fun plantStale(context: Context, type: String = "video"): File? = runCatching {
        val dir = File(FileUtil.getStagingPath(type)).apply { mkdirs() }
        val file = File(dir, "stale-sweep-test.bin")
        file.writeText("stale")
        file.setLastModified(System.currentTimeMillis() - 2L * 24L * 60L * 60L * 1000L)
        Log.i(TAG, "planted path=${file.absolutePath} exists=${file.exists()} size=${file.length()}")
        file
    }.getOrNull()

    fun sweep(context: Context) {
        var files = 0
        var failed = 0
        var bytes = 0L
        val now = System.currentTimeMillis()
        STAGING_TYPES.forEach { type ->
            val dir = File(FileUtil.getStagingPath(type))
            val children = dir.listFiles()
            // the directories it looked at, not only the ones it changed: a sweep that reports
            // removed=0 without saying where it looked cannot be told from a sweep pointed at the
            // wrong folder, which is the state the smoke run kept reporting
            Log.i(
                TAG,
                "dir=$type path=${dir.absolutePath} exists=${dir.exists()} canRead=${dir.canRead()} " +
                    "parentExists=${dir.parentFile?.exists() == true} children=${children?.size ?: -1}"
            )
            if (children == null) return@forEach
            children.forEach { child ->
                val limit = if (child.name.endsWith(".part")) STALE_PART_MS else STALE_MS
                if (child.isFile && now - child.lastModified() > limit) {
                    val size = child.length()
                    if (child.delete()) {
                        files++
                        bytes += size
                    } else {
                        // a delete the file system refuses is not the same as nothing to do, and the
                        // smoke run could not tell them apart: it planted a file into a directory the
                        // shell user owns, the app's delete was refused, and the log said removed=0
                        failed++
                    }
                }
            }
            // an empty folder is the normal state after a clean publish; leaving the folders
            // themselves is what lets the engine write into them without a permission dance
        }
        Log.i(TAG, "removed=$files failed=$failed bytes=$bytes")
    }
}
