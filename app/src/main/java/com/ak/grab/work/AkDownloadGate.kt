package com.ak.grab.work

import java.util.concurrent.atomic.AtomicBoolean

/**
 * One download at a time, and the answer comes from this process rather than from WorkManager.
 *
 * The guard this replaces asked WorkManager how many work items tagged "download" were RUNNING and
 * refused to start when the answer was over one. That question has two ways to lie. Two items
 * queued together are two workers, and each of them counted the other, so both refused and neither
 * ran. And a work record left RUNNING by a process that was killed - a force-stop, the system
 * reclaiming memory, the user swiping the app away - stays RUNNING long enough that every later
 * worker refuses too: the smoke watched that refusal repeat across four different process ids.
 *
 * An in-memory flag cannot outlive the process that set it, so a dead download never blocks a live
 * one, and two workers in the same process still take turns. Nothing here is persisted, on purpose.
 */
object AkDownloadGate {
    private val busy = AtomicBoolean(false)

    /** True when this caller now owns the gate; false when an item is already being processed. */
    fun tryEnter(): Boolean = busy.compareAndSet(false, true)

    fun exit() {
        busy.set(false)
    }
}
