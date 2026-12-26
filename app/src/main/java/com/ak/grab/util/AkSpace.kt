package com.ak.grab.util

import android.content.Context
import android.os.StatFs
import android.util.Log
import java.io.File

/**
 * A download does not start on a disk that cannot hold it.
 *
 * The failure this prevents is the worst kind of quiet: the engine writes until the disk is full, the
 * write fails part-way, and what is left is a broken file in a staging folder and a row that says the
 * download failed for no stated reason. Better to say no at the door.
 *
 * The floor is deliberately blunt. The size the app knows is a string from the engine ("30.5 MB"), and
 * parsing that to the byte and trusting it would refuse downloads the engine could have finished with
 * a smaller format. So the rule is: if the disk has less than [FLOOR_BYTES] free, nothing new starts.
 * That is the state where a download is going to fail anyway, whatever its size.
 *
 * The line it logs is the proof the check ran and what it saw: `AKSPACE freeMb=<n> action=allowed|refused`.
 */
object AkSpace {

    private const val TAG = "AKSPACE"

    /** Below this, a download is not worth starting. */
    private const val FLOOR_BYTES = 250L * 1024L * 1024L

    /** Set by a run that needs the disk to look full without filling it. Null means the real disk. */
    @Volatile
    var forcedFreeBytes: Long? = null

    fun availableBytes(context: Context): Long {
        forcedFreeBytes?.let { return it }
        val root = runCatching { File(FileUtil.getDefaultApplicationPath()) }.getOrNull()
        val path = (root ?: context.filesDir)?.absolutePath ?: return Long.MAX_VALUE
        return runCatching { StatFs(path).availableBytes }.getOrElse { Long.MAX_VALUE }
    }

    /** True when there is room to start. */
    fun hasRoom(context: Context): Boolean {
        val free = availableBytes(context)
        val ok = free >= FLOOR_BYTES
        Log.i(TAG, "freeMb=${free / (1024 * 1024)} action=${if (ok) "allowed" else "refused"}")
        return ok
    }
}
