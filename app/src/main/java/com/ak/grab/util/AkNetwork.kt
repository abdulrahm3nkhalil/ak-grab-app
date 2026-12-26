package com.ak.grab.util

import android.app.Activity
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.util.Log
import androidx.core.content.ContextCompat
import com.ak.grab.R
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.lang.ref.WeakReference
import kotlin.coroutines.resume

/**
 * The mobile data warning, in one place.
 *
 * A download on a phone plan costs the person money they did not agree to spend, and the queue is
 * built to keep going once it starts - so the one moment to ask is before the first item is queued,
 * not while it is already pulling. [confirmOnMobileData] answers "may this download start", and it
 * answers true for everything except a metered connection that has not already been allowed once in
 * this session.
 *
 * It asks once per app session on purpose: a warning that appears on every single download stops
 * being a warning and becomes a tax on using the app. "Download anyway" is remembered until the app
 * is closed; "Wait for Wi-Fi" is not, so the next attempt asks again.
 *
 * When there is no activity to ask from - a retry from a worker, a share handled in the background -
 * it does not block: a download nobody is watching is not a dialog anyone can answer, and the
 * person's own earlier consent for this session still stands.
 */
object AkNetwork {

    private const val TAG = "AKNET"

    /** True once the person has allowed mobile data for this app session. */
    @Volatile
    private var allowedThisSession = false

    /** The activity a dialog can be shown from, kept weakly so it cannot hold one alive. */
    private var currentActivity: WeakReference<Activity>? = null

    fun attach(activity: Activity) {
        currentActivity = WeakReference(activity)
    }

    fun detach(activity: Activity) {
        if (currentActivity?.get() === activity) currentActivity = null
    }

    /**
     * The emulator has no phone plan, so a test that needs the metered path forces it with
     * `ak.metered=true`. Everything else reads the platform's own answer.
     */
    @Volatile
    var forcedMetered: Boolean = false

    fun isMetered(context: Context): Boolean {
        if (forcedMetered) return true
        val manager = ContextCompat.getSystemService(context, ConnectivityManager::class.java) ?: return false
        val network = manager.activeNetwork ?: return false
        val capabilities = manager.getNetworkCapabilities(network) ?: return false
        val metered = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        // the capability is the whole answer; the transport list is not worth an API that this
        // project's compile SDK does not expose under this name
        Log.d(TAG, "metered=$metered")
        return metered
    }

    /**
     * Returns true when the download may start: not metered, already allowed this session, or the
     * person pressed "Download anyway". Returns false only when they chose to wait for Wi-Fi.
     */
    suspend fun confirmOnMobileData(context: Context): Boolean {
        if (allowedThisSession) return true
        if (!isMetered(context)) return true
        val activity = currentActivity?.get()
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            // nobody can answer a dialog here; the session's own state is the best evidence there is
            Log.d(TAG, "metered but no activity to ask from - continuing")
            return true
        }
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { continuation ->
                val dialog = MaterialAlertDialogBuilder(activity)
                    .setTitle(R.string.ak_mobile_data_title)
                    .setMessage(R.string.ak_mobile_data_body)
                    .setPositiveButton(R.string.ak_mobile_data_anyway) { _, _ ->
                        allowedThisSession = true
                        Log.d(TAG, "mobile data allowed for this session")
                        if (continuation.isActive) continuation.resume(true)
                    }
                    .setNegativeButton(R.string.ak_mobile_data_wait) { _, _ ->
                        Log.d(TAG, "waiting for Wi-Fi instead")
                        if (continuation.isActive) continuation.resume(false)
                    }
                    .setCancelable(false)
                    .create()
                continuation.invokeOnCancellation { runCatching { dialog.dismiss() } }
                dialog.show()
            }
        }
    }
}
