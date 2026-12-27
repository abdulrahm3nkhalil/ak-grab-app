package com.ak.grab.util

import android.content.SharedPreferences

/**
 * The file name template a download falls back to.
 *
 * yt-dlp prints "NA" for a field an item does not have, so a template that starts with
 * "%(uploader).30B" put "NA - " in front of every file from a page with no uploader - which is
 * every direct link and every generic page. The uploader part is conditional now: it appears only
 * when the item has one, with its separator, so a file without an uploader is just its title.
 */
object FileNameTemplate {

    const val DEFAULT = "%(uploader,channel,creator|)s%(uploader,channel,creator& - |)s%(title).170B"

    /** What earlier builds wrote as the default. A stored copy of it was never a choice. */
    const val LEGACY_DEFAULT = "%(uploader).30B - %(title).170B"

    private val KEYS = listOf("file_name_template", "file_name_template_audio")

    /**
     * The default is stored as a value like any other, so a new default never reaches anyone who
     * already has the app: they keep the stored old one and keep getting "NA - " in every name.
     * Rewrite a stored value that is exactly the old default. Anything else is a template the
     * person wrote, and it stays.
     */
    fun migrateStoredDefaults(preferences: SharedPreferences) {
        val editor = preferences.edit()
        var changed = false
        KEYS.forEach { key ->
            if (preferences.getString(key, null) == LEGACY_DEFAULT) {
                editor.putString(key, DEFAULT)
                changed = true
            }
        }
        // the preset chips keep their own copy, and a chip still holding the old default would put
        // "NA - " back on the next download named by hand
        val presets = preferences.getStringSet("filename_templates", null)
        if (presets != null && presets.contains(LEGACY_DEFAULT)) {
            val updated = presets.toMutableSet()
            updated.remove(LEGACY_DEFAULT)
            updated.add(DEFAULT)
            editor.putStringSet("filename_templates", updated)
            changed = true
        }
        if (changed) editor.apply()
    }
}
