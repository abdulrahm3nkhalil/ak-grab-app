package com.ak.grab.util

import com.ak.grab.database.models.Format

/**
 * Which of the card's two lists a format belongs to.
 *
 * A link straight to a file - an mp3, an m4a, an mp4 - comes back from yt-dlp as one format with no
 * codec names at all, because the engine never opened the file to look. The card used to require a
 * codec name before it would place a format in either list, so a direct link showed nothing in
 * either group and said "No audio for this link" about a real audio file. That empty audio group
 * also hid the Tags chip, which lives inside it, so a direct audio link could not be tagged at all.
 *
 * When both codec names are missing, the extension decides. An explicit "none" is not a missing
 * name - it is the engine saying this format carries no video (or no audio) - and is left alone.
 */
object FormatKinds {

    private val AUDIO_CONTAINERS = setOf(
        "m4a", "mp3", "opus", "ogg", "oga", "flac", "wav", "aac", "wma", "mka", "weba", "aiff", "alac"
    )

    fun isAudio(format: Format): Boolean {
        val carriesNoVideo = format.vcodec.isBlank() || format.vcodec.equals("none", true)
        if (format.acodec.isNotBlank() && !format.acodec.equals("none", true)) return carriesNoVideo
        return format.acodec.isBlank() && format.vcodec.isBlank() && isAudioContainer(format.container)
    }

    fun isVideo(format: Format): Boolean {
        if (format.vcodec.isNotBlank()) return !format.vcodec.equals("none", true)
        return format.acodec.isBlank() && !isAudioContainer(format.container)
    }

    fun isAudioContainer(container: String?): Boolean {
        val extension = container?.trim()?.lowercase() ?: return false
        return extension in AUDIO_CONTAINERS
    }
}
