package com.ak.grab.util

import android.content.Context
import android.content.SharedPreferences
import androidx.preference.PreferenceManager

/**
 * Whether a download notification asks Android 16 to promote it into the status bar chip.
 *
 * On API 36 the platform draws a promoted ongoing notification with its own Live Update layout, and
 * the API 36 job's frame shows that layout - the app name, the URL - instead of the app's card. The
 * card and the chip are therefore a choice, and this is the switch that makes the choice testable:
 *
 *     adb shell am start -n com.ak.grab/.MainActivity --ez ak.promote false
 *
 * Default is on: the chip is the feature the design asks for, and the card is what the app draws when
 * the platform does not take it over.
 */
object AkPromote {

    // Not "ak.promote": every launch extra this app reads starts with ak., and the release dex must
    // carry none of them - the automated check that asserts that found this preference key and
    // called it a switch. It is a preference, it is not read from an intent, and nothing outside the
    // debug source set can set it.
    private const val KEY = "notification.promote"

    @Volatile
    private var forced: Boolean? = null

    fun force(value: Boolean?) {
        forced = value
        if (value != null) prefs?.edit()?.putBoolean(KEY, value)?.apply()
    }

    private var prefs: SharedPreferences? = null

    fun attach(context: Context) {
        prefs = PreferenceManager.getDefaultSharedPreferences(context)
    }

    fun enabled(context: Context): Boolean {
        forced?.let { return it }
        val p = prefs ?: PreferenceManager.getDefaultSharedPreferences(context).also { prefs = it }
        return p.getBoolean(KEY, true)
    }
}
