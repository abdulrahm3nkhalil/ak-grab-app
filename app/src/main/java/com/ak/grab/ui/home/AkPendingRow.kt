package com.ak.grab.ui.home

import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * The download that has been asked for and does not exist yet: #14 of the fifteen animations.
 *
 * The panel's DOWNLOAD press used to be silent until the database row existed, so on a slow queue a
 * press looked like nothing had happened. The press publishes what it is about to queue here, the
 * home queue draws one provisional row from it at zero percent, and the row is taken down the moment
 * it is no longer true: when a real row with the same link arrives, when the worker refuses the link,
 * or when nothing arrives inside [LIFETIME_MS].
 *
 * The order matters. A provisional row that outlives a refusal is a row claiming a download that the
 * app already said no to, which is exactly the lie the refusal case exists to prevent, so every
 * refusal path clears it and the window is a backstop rather than a promise.
 */
object AkPendingRow {

    /** How long a provisional row may stand in for a row that never arrived. */
    const val LIFETIME_MS = 8_000L

    data class Pending(val url: String, val title: String, val startedAt: Long)

    private val _pending = MutableStateFlow<Pending?>(null)
    val pending: StateFlow<Pending?> = _pending

    /**
     * Every transition is logged, because the row's whole life is a couple of seconds and a dump is
     * slower than that: the run's own log is what can be read afterwards to say the row appeared and
     * why it went.
     */
    private const val TAG = "AKGRAB_PENDING"

    /** Called by the one start path, before the item is handed to the queue. */
    fun publish(url: String, title: String) {
        _pending.value = Pending(url, title, System.currentTimeMillis())
        Log.i(TAG, "published url=$url title=$title")
    }

    /**
     * Pass the link to drop only that row; pass nothing to drop whatever is standing. The reason is
     * logged with it: replaced, refused, not-ready or expired.
     */
    fun clear(url: String? = null, reason: String = "cleared") {
        val standing = _pending.value ?: return
        if (url == null || standing.url == url) {
            _pending.value = null
            Log.i(TAG, "cleared reason=$reason url=${standing.url}")
        }
    }

    fun isExpired(pending: Pending, now: Long = System.currentTimeMillis()): Boolean =
        now - pending.startedAt > LIFETIME_MS
}
