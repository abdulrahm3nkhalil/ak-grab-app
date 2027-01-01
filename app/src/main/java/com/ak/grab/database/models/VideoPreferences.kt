package com.ak.grab.database.models

import android.os.Parcelable
import kotlinx.parcelize.Parcelize

@Parcelize
data class VideoPreferences (
    var embedSubs: Boolean = true,
    var addChapters: Boolean = true,
    var splitByChapters: Boolean = false,
    var sponsorBlockFilters: ArrayList<String> = arrayListOf(),
    var writeSubs: Boolean = false,
    var writeAutoSubs: Boolean = false,
    var burnSubs: Boolean = false,
    var subsLanguages: String = ".*-orig",
    var audioFormatIDs : ArrayList<String> = arrayListOf(),
    var alsoDownloadAsAudio: Boolean = false,
    var recodeVideo: Boolean = false,
    var liveFromStart: Boolean = false,
    var waitForVideoMinutes: Int = 0,
    var compatibilityMode: Boolean = false,
    var embedThumbnail: Boolean = false,
    var cropValues: String = "",
    /** tags edited in the metadata sheet, by ffmpeg tag name; empty means the site decides */
    var metadataTags: HashMap<String, String> = hashMapOf()
) : Parcelable
