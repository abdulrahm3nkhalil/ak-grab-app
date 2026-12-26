package com.ak.grab.database.models

import android.os.Parcelable
import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey
import com.ak.grab.database.enums.DownloadType
import kotlinx.parcelize.Parcelize

@Entity(tableName = "downloads")
@Parcelize
data class DownloadItem(
    @PrimaryKey(autoGenerate = true)
    var id: Long,
    var url: String,
    var title: String,
    var author: String,
    var thumb: String,
    var duration: String,
    var type: DownloadType,
    var format: Format,
    @ColumnInfo(defaultValue = "Default")
    var container: String,
    @ColumnInfo(defaultValue = "")
    var downloadSections: String,
    var allFormats: MutableList<Format>,
    var downloadPath: String,
    var website: String,
    val downloadSize: String,
    var playlistTitle: String,
    val audioPreferences : AudioPreferences,
    val videoPreferences: VideoPreferences,
    @ColumnInfo(defaultValue = "")
    var extraCommands: String,
    var customFileNameTemplate: String,
    var SaveThumb: Boolean,
    @ColumnInfo(defaultValue = "Queued")
    var status: String,
    @ColumnInfo(defaultValue = "0")
    var downloadStartTime: Long,
    var logID: Long?,
    @ColumnInfo(defaultValue = "")
    var playlistURL: String? = "",
    @ColumnInfo(defaultValue = "")
    var playlistIndex: Int? = null,
    @ColumnInfo(defaultValue = "0")
    var incognito: Boolean = false,
    @ColumnInfo(defaultValue = "[]")
    var availableSubtitles: List<String> = listOf(),
    var rowNumber: Int = 0,
    @ColumnInfo(defaultValue = "0")
    var queueOrder: Int = 0,
    @ColumnInfo(defaultValue = "0")
    var mergeCuts: Boolean = false,
    // per download, chosen on the More options screen: SponsorBlock is an app-wide preference in
    // the settings, but a single download can want it on or off regardless. The Kotlin default is
    // the app-wide default, so an item built anywhere - a history re-download, a saved item queued
    // from another path - starts on, which is what "a new item inherits the setting" promises. Only
    // two constructors read the preference; everything else fell through to false and the More
    // options row then showed OFF as if that had been a choice. The column default stays "0": it is
    // only ever used by SQL that inserts a row without naming this column, and changing it would be
    // a schema change for no gain.
    @ColumnInfo(defaultValue = "0")
    var useSponsorBlock: Boolean = true
) : Parcelable