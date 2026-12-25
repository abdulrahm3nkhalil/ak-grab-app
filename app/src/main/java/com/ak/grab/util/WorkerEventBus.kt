package com.ak.grab.util

import com.ak.grab.work.DownloadWorker
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow

object WorkerEventBus {
    private val _events = MutableSharedFlow<DownloadWorker.WorkerProgress>(extraBufferCapacity = 1)
    val events = _events.asSharedFlow()

    /** The last step the bar was allowed to show, so only real steps are reported. */
    @Volatile
    private var lastStep = -1

    fun post(event: DownloadWorker.WorkerProgress) {
        // Every progress in the app passes through here, so this is where the bar's own steps are
        // timed - not in one screen's collector, which only reports while that screen is on top.
        val step = AkMotion.steppedProgress(event.progress)
        if (step != lastStep) {
            lastStep = step
            AkTrace.frame("progress", step, "raw=${event.progress}")
        }
        _events.tryEmit(event)
    }
}
