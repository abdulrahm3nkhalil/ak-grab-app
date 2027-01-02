package com.ak.grab.util

import com.ak.grab.work.isDownloadRunning
import android.content.Context
import android.util.Log
import com.ak.grab.database.DBManager
import com.ak.grab.database.repository.DownloadRepository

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

        // A worker that is genuinely running owns its rows; only orphans are taken. The helper is
        // named for what it answers - "is any download running" - because the old one answered "is
        // more than one running", which is the right question inside a worker and the wrong one here.
        val running = runCatching<Boolean> {
            androidx.work.WorkManager.getInstance(context).isDownloadRunning("download")
        }.getOrDefault(false)
        if (running) {
            Log.i(TAG, "stale=? skipped: a download worker is already running")
            return
        }

        // Everything the queue was holding when the process died, not only the Active rows: a kill
        // can also leave the row at Queued (the worker never got to it, or WorkManager cancelled it
        // on the way out), and a Queued row nobody starts is the same corpse the Active one was - it
        // sits in the queue forever because the worker only runs when a person presses something.
        // The smoke run showed exactly that: after a force-stop the line was
        // `stale=0 requeued=0 started=false` and no file ever landed.
        val rows = runCatching { dao.getRecoverableDownloads() }.getOrElse {
            Log.i(TAG, "stale=? could not read the queue: ${it.message}")
            return
        }
        // A Scheduled row is not interrupted work: the person asked for it to run later, and starting
        // it at launch would run a download at the wrong time.
        // What is NOT in the set, and why, because both were here and both were wrong:
        //
        // Processing is the state of a row while the download card is still fetching formats, before
        // DOWNLOAD has been pressed. Requeuing it started a download the person was still deciding
        // about - open a link, close the app, open it again, and it is downloading at the default
        // format, spending his data on something he never chose. Those rows are deleted instead, which
        // is what the next format fetch does anyway.
        //
        // QueuedPaused is a download he paused. The app already has exactly one thing that resumes a
        // paused row (the resume-all query), and launching the app is not it.
        val stale = rows.filter {
            it.status == DownloadRepository.Status.Active.toString() ||
                it.status == DownloadRepository.Status.Queued.toString()
        }
        val abandoned = rows.filter { it.status == DownloadRepository.Status.Processing.toString() }
        if (abandoned.isNotEmpty()) {
            runCatching { dao.deleteByIds(abandoned.map { it.id }) }
            Log.i(TAG, "dropped ${abandoned.size} processing row(s): the card was never confirmed")
        }
        // The worker posts one ongoing notification per download, keyed by the row's id, and that one
        // is not the foreground service's: nothing removes it when the process dies. A kill therefore
        // left "Downloading..." in the shade for a download that no longer existed, and these rows are
        // the only record of which notifications those were. C6 in docs/REVIEW-29.md.
        runCatching {
            val notifications = androidx.core.app.NotificationManagerCompat.from(context)
            (stale + abandoned).forEach { notifications.cancel(it.id.toInt()) }
        }.onFailure { Log.i(TAG, "could not clear stale notifications: ${it.message}") }
        if (stale.isEmpty()) {
            Log.i(TAG, "stale=0 queued=0 requeued=0 started=false")
            return
        }
        val active = stale.count { it.status == DownloadRepository.Status.Active.toString() }

        val queued = stale.map { it.copy(status = DownloadRepository.Status.Queued.toString()) }
        runCatching { dao.setStatusMultiple(stale.map { it.id }, DownloadRepository.Status.Queued.toString()) }
            .onFailure { Log.i(TAG, "stale=${stale.size} could not requeue: ${it.message}") }
        val started = runCatching { repository.startDownloadWorker(queued, context) }
        Log.i(
            TAG,
            "stale=$active queued=${stale.size - active} requeued=${queued.size} started=${started.isSuccess} " +
                "error=${started.exceptionOrNull()?.message ?: "none"}"
        )
    }
}
