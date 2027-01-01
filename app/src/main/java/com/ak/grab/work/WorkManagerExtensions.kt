package com.ak.grab.work

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.NetworkType
import androidx.work.WorkInfo
import androidx.work.WorkManager
import kotlinx.coroutines.delay

val Context.workManager: WorkManager
    get() = WorkManager.getInstance(this)

/**
 * True when any worker with this tag is RUNNING, whoever is asking. This is the meaning a caller
 * outside the worker needs: "is a download in flight at all".
 */
fun WorkManager.isDownloadRunning(tag: String): Boolean =
    this.getWorkInfosByTag(tag).get().any { it.state == WorkInfo.State.RUNNING }

/**
 * True when a worker with this tag is RUNNING other than the one asking. A worker that calls this is
 * already RUNNING itself, so the count includes it and "more than one" means someone else is at work.
 *
 * Both meanings used to share one function that answered "more than one", and AkResume read it as
 * "any": with exactly one download running it answered no, AkResume requeued the row of the download
 * that was running, and the restarted worker killed the engine mid-download. Two names, two
 * meanings, and the call site now says which one it wants.
 */
fun WorkManager.isOtherDownloadRunning(tag: String): Boolean =
    this.getWorkInfosByTag(tag).get().count { it.state == WorkInfo.State.RUNNING } > 1

/**
 * How many work items with this tag are RUNNING, this one included.
 *
 * The count is the honest form of the question: "is another one running" is this minus one, and a
 * worker that wants to say why it did not start needs the number, not a boolean that hides it.
 */
fun WorkManager.runningDownloadCount(tag: String): Int =
    this.getWorkInfosByTag(tag).get().count { it.state == WorkInfo.State.RUNNING }

fun networkConstraints(prefs: SharedPreferences): Constraints {
    val allowMetered = prefs.getBoolean("metered_networks", true)
    return Constraints.Builder()
        .setRequiredNetworkType(if (allowMetered) NetworkType.CONNECTED else NetworkType.UNMETERED)
        .build()
}

/**
 * Makes this worker run in the context of a foreground service.
 *
 * Note that this function is a no-op if the process is subject to foreground
 * service restrictions.
 *
 * Moving to foreground service context requires the worker to run a bit longer,
 * allowing Service.startForeground() to be called and avoiding system crash.
 */
suspend fun CoroutineWorker.setForegroundSafely() {
    try {
        setForeground(getForegroundInfo())
        delay(500)
    } catch (e: IllegalStateException) {
        Log.e("ERROR", "Not allowed to set foreground job")
    }
}