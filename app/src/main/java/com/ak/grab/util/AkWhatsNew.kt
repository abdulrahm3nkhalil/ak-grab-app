package com.ak.grab.util

import android.content.Context
import androidx.preference.PreferenceManager
import com.ak.grab.BuildConfig

/**
 * Whether this launch is the first one after an update.
 *
 * A person who updates the app has no way of knowing what changed: the changelog is three taps
 * inside Settings and nobody goes looking. This is the one-line test that decides whether the app
 * says so itself.
 *
 * It stores the version code it has seen on every launch and answers "was the stored one older?".
 * A first install stores the current code and answers no - a person who just installed the app has
 * nothing to catch up on, and a "what's new" on the very first screen of a new install is noise.
 */
object AkWhatsNew {

    private const val PREF = "last_seen_version_code"

    fun firstLaunchAfterUpdate(context: Context): Boolean {
        val preferences = PreferenceManager.getDefaultSharedPreferences(context)
        val seen = preferences.getInt(PREF, 0)
        val current = BuildConfig.VERSION_CODE
        if (seen == current) return false
        // Committed, not applied: apply() writes on a background thread, and a process that is killed
        // in the second after the dialog is drawn takes the write with it, so the next launch asks
        // again. Run 52950108990 is that, twice: the dialog appeared, the app was force-stopped, and
        // the next launch showed "What's new in 4.1.0" once more. One integer is cheap enough to
        // write before the screen is built.
        preferences.edit().putInt(PREF, current).commit()
        return seen != 0 && seen < current
    }
}
