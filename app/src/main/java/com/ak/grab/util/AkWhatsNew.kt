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
        preferences.edit().putInt(PREF, current).apply()
        return seen != 0 && seen < current
    }
}
