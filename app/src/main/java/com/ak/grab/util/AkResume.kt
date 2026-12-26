package com.ak.grab.util

import android.content.Context
import android.util.Log
import com.ak.grab.database.DBManager
import com.ak.grab.database.repository.DownloadRepository
import com.ak.grab.work.isRunning

/**
 * A download that was running when the app was killed is picked up again on the next launch.
 *
 * When the process dies, the worker dies with it and the row it was writing stays at Active forever:
 * the queue screen shows a download that will never move, the item can never be started again because
 * the queue only picks up Queued rows, and the part file it wrote sits in the cache folder until the
 * sweep takes it. Nothing in the app ever looks at an Active row on a cold start, which is why this is
 * a feature and not a bug fix: no code path was wrong, there was simply no path.
 *
 * The rule is the process, not the row: this runs from `MainActivity.onCreate`, so any Active row at
 * that moment belongs to a worker that no longer exists. The rows go back to Queued and the worker is
 * started again; yt-dlp's own `--continue` picks up the part file, so the download resumes rather than
 * restarting from zero.
 *
 * It runs from the activity and not from `App.onCreate` because of what the first version did: started
 * during application start-up, before the engine was unpacked and before any screen existed, the
 * restarted worker spun without ever running yt-dlp - and because a worker was then "running", every
 * later download in that session was refused by the queue's own guard. One resumed download with no
 * engine in front of it blocked all of them.
 *
 * The line it logs is the proof: `AKRESUME stale=<n> requeued=<n> started=<true|false>`.
 */
object AkResume {

    private const val TAG = "AKRESUME"

    suspend fun recover(context: Context) {
        val db = DBManager.getInstance(context)
        val dao = db.downloadDao
        val repository = DownloadRepository(dao)

        // a worker that is genuinely running owns its rows; only orphans are taken
        val running = runCatching<Boolean> {
            androidx.work.WorkManager.getInstance(context).isRunning("download")
        }.getOrDefault(false)
        if (running) {
            Log.i(TAG, "stale=? skipped: a download worker is already running")
            return
        }

        val stale = runCatching { dao.getActiveDownloadsList() }.getOrElse {
            Log.i(TAG, "stale=? could not read the queue: ${it.message}")
            return
        }
        if (stale.isEmpty()) {
            Log.i(TAG, "stale=0 requeued=0 started=false")
            return
        }

        val queued = stale.map { it.copy(status = DownloadRepository.Status.Queued.toString()) }
        runCatching { dao.setStatusMultiple(stale.map { it.id }, DownloadRepository.Status.Queued.toString()) }
            .onFailure { Log.i(TAG, "stale=${stale.size} could not requeue: ${it.message}") }
        val started = runCatching { repository.startDownloadWorker(queued, context) }
        Log.i(
            TAG,
            "stale=${stale.size} requeued=${queued.size} started=${started.isSuccess} " +
                "error=${started.exceptionOrNull()?.message ?: "none"}"
        )
    }
}
