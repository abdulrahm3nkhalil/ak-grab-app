package com.ak.grab.util

import com.ak.grab.database.models.Format

/**
 * A direct media link comes back from the extractor as one format that carries both the picture and
 * the sound, so the audio group has nothing to list: it looks for formats whose note says audio, and
 * there are none. This adds the one row that group is missing, and nothing else - the file is already
 * on the server as a whole, so keeping only its sound is the extractor's job (`-x`), not a different
 * stream to fetch.
 */
object DirectMediaUtil {

    const val AUDIO_ROW_ID = "ak-audio"

    private val MEDIA_EXTENSIONS = listOf(
        ".mp4", ".m4v", ".mkv", ".webm", ".mov", ".avi", ".flv", ".ts",
        ".m4a", ".mp3", ".aac", ".ogg", ".oga", ".opus", ".flac", ".wav"
    )

    /** Whether this is a media file served as itself rather than a page that has one behind it. */
    fun isDirectMediaFile(url: String?): Boolean {
        if (url.isNullOrBlank()) return false
        val path = url.lowercase().substringBefore('?').substringBefore('#')
        if (!(path.startsWith("http://") || path.startsWith("https://"))) return false
        return MEDIA_EXTENSIONS.any { path.endsWith(it) }
    }

    /**
     * The list the panel should show: unchanged unless the result is exactly one direct media file
     * with both codecs, in which case one audio row is added beside it. A list of many formats is a
     * real catalogue and is left alone; the extractor already knows how to split those.
     */
    fun audioRowFor(url: String?, formats: List<Format>): List<Format> {
        if (formats.size != 1) return formats
        val only = formats.first()
        if (formats.any { it.format_id == AUDIO_ROW_ID }) return formats
        if (!isDirectMediaFile(url)) return formats
        val hasVideo = only.vcodec.isNotBlank() && !only.vcodec.equals("none", ignoreCase = true)
        val hasAudio = only.acodec.isNotBlank() && !only.acodec.equals("none", ignoreCase = true)
        if (!hasVideo || !hasAudio) return formats
        return formats + Format(
            format_id = AUDIO_ROW_ID,
            container = "m4a",
            vcodec = "none",
            acodec = only.acodec,
            filesize = only.filesize,
            format_note = "audio",
            url = only.url,
            isFilesizeApprox = only.isFilesizeApprox
        )
    }
}
