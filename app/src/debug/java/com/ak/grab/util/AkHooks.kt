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
        if (intent?.hasExtra("ak.notif-card") == true) {
            // The card's frames used to depend on a whole smoke suite downloading a fixture at 200
            // percent, so a failure anywhere else in the suite cost the picture too. This raises the
            // finished card directly: the notification is the same one a finished download builds,
            // with a real file behind it so both of its actions resolve.
            val title = intent.getStringExtra("ak.notif-card").orEmpty()
                .ifBlank { "This_is_a_long_video_title_that_will_not_fit_on_one_line_in_the_card_1080p" }
            runCatching {
                val dir = java.io.File(context.filesDir, "harness")
                dir.mkdirs()
                val file = java.io.File(dir, "$title.mp4")
                if (!file.exists()) file.writeText("ak grab harness card")
                val util = com.ak.grab.util.NotificationUtil(context)
                // The finished channel is made at app start, and on this harness path it was not
                // there yet: notify() on a channel that does not exist throws, the card never
                // posted, and the shade showed nothing. Make it first, then post.
                runCatching { util.createNotificationChannel() }
                util.createDownloadFinished(
                    9001L,
                    title,
                    com.ak.grab.database.enums.DownloadType.video,
                    listOf(file.absolutePath),
                    context.resources,
                    "mp4"
                )
            }.onFailure {
                android.util.Log.e("AKHOOK", "the harness card did not post: ${it}")
            }
        }
        if (intent?.hasExtra("ak.promote") == true) {
            AkPromote.force(intent.getBooleanExtra("ak.promote", true))
        }
    }
}
