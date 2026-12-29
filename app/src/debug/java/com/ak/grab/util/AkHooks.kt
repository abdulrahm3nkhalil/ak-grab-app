package com.ak.grab.util

import android.content.Context
import android.content.Intent

/**
 * The launch-intent switches the automated runs use: ak.trace, ak.metered, ak.plant-stale,
 * ak.free-reset, ak.free-mb, ak.promote.
 *
 * This is the debug build's version, and the only one that reads those extras. MainActivity and
 * ShareActivity are exported - one is the launcher, the other is a share target - so in a release
 * build any installed app could send ak.free-mb and make every download refuse, or ak.plant-stale and
 * write files into app storage. The release source set carries an empty version of this object, so
 * the release dex has none of these strings and nothing to reach.
 */
object AkHooks {

    fun apply(context: Context, intent: Intent?, forwarded: Intent? = null) {
        // Sticky, not assigned: a run turns tracing on once and it stays on for that process. The
        // share sheet and the return to the main screen arrive with intents that carry no extras, and
        // an assignment here switched the trace off in the middle of the recording - the progress beat
        // then logged no frames at all and read as a broken bar when the bar was fine.
        if (intent?.getBooleanExtra("ak.trace", false) == true ||
            forwarded?.getBooleanExtra("ak.trace", false) == true
        ) {
            AkTrace.enabled = true
        }
        AkNetwork.forcedMetered = intent?.getBooleanExtra("ak.metered", false) == true
        if (intent?.hasExtra("ak.plant-stale") == true) {
            // a run that needs a stale staged file the app can actually delete: written by the app,
            // dated two days back, swept on the next launch
            AkCleanup.plantStale(context)
        }
        if (intent?.hasExtra("ak.free-reset") == true) {
            AkSpace.forcedFreeBytes = null
        }
        if (intent?.hasExtra("ak.free-mb") == true) {
            AkSpace.forcedFreeBytes = intent.getIntExtra("ak.free-mb", 0).toLong() * 1024L * 1024L
        }
        if (intent?.hasExtra("ak.clipboard") == true) {
            // The clipboard is the input for one real bug: the button that offers a copied link. A
            // shell cannot set a clip on this platform, and a test that types into a field and
            // copies it is a test of the keyboard, so the run states the clip it means.
            val text = intent.getStringExtra("ak.clipboard").orEmpty()
            runCatching {
                val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText("ak", text))
            }
        }
        if (intent?.hasExtra("ak.promote") == true) {
            AkPromote.force(intent.getBooleanExtra("ak.promote", true))
        }
    }
}
