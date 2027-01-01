package com.ak.grab.database.models

import android.os.Parcelable
import kotlinx.parcelize.Parcelize

@Parcelize
data class AudioPreferences(
    var embedThumb: Boolean = true,
    var cropThumb: Boolean? = null,
    var splitByChapters: Boolean = false,
    var sponsorBlockFilters: ArrayList<String> = arrayListOf(),
    var bitrate: String = "",
    var embedLyrics: Boolean = false,
    var saveLrc: Boolean = false,
    /** lrclib track id picked by the user, 0 = match automatically */
    var lyricsId: Long = 0,
    /** milliseconds added to synced lyrics timestamps */
    var lyricsOffset: Long = 0,
    /** tags edited in the metadata sheet, by ffmpeg tag name; empty means the site decides */
    var metadataTags: HashMap<String, String> = hashMapOf()
) : Parcelable
