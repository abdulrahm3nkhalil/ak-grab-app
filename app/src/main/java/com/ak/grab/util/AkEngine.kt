package com.ak.grab.util

import android.content.Context
import android.util.Log
import com.ak.grab.core.RuntimeManager
import com.ak.grab.core.models.YTDLRequest

/**
 * Whether the downloader's engine can actually run.
 *
 * The engine is yt-dlp, which is a Python program with its own Python and ffmpeg bundled in the APK.
 * When one of those is missing, a download does not fail loudly: the worker starts, the row goes
 * Active, no output is produced and the queue empties itself. That silent state is what every
 * "download never landed" failure on the emulator turned out to be, and nothing in the app said so.
 *
 * The probe is `yt-dlp --version` - the same call the app already makes at launch - run once per
 * process and remembered, because it costs a process start.
 *
 * The line it logs is the proof: `AKENGINE ready=true|false detail=<what came back>`.
 */
object AkEngine {

    private const val TAG = "AKENGINE"

    @Volatile
    private var cached: Boolean? = null

    @Volatile
    private var detail: String = ""

    fun ready(context: Context): Boolean {
        cached?.let { return it }
        val result = runCatching {
            val request = YTDLRequest(emptyList())
            request.addOption("--version")
            RuntimeManager.getInstance().execute(request).out.lineSequence()
                .map { it.trim() }
                .firstOrNull { it.isNotBlank() } ?: ""
        }
        val ok = result.getOrNull()?.isNotEmpty() == true
        detail = result.exceptionOrNull()?.message ?: result.getOrNull() ?: "no answer"
        cached = ok
        Log.i(TAG, "ready=$ok detail=$detail")
        return ok
    }

    /** For a run that needs to know again after something changed on disk. */
    fun forget() {
        cached = null
    }
}
