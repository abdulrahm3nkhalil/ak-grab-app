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

    private val STAGING_TYPES = listOf("video", "audio", "other")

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
                if (child.isFile && now - child.lastModified() > STALE_MS) {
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
