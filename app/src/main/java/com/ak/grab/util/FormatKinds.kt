package com.ak.grab.util

import com.ak.grab.database.models.Format

/**
 * Which of the card's two lists a format belongs to.
 *
 * A link straight to a file is where this went wrong. The engine answers two different ways, and
 * neither carries an audio codec name:
 *
 *   an m4a: {"ext": "m4a", "vcodec": "none", "acodec": null}
 *   an mp4: {"ext": "mp4", "vcodec": null,  "acodec": null}
 *
 * "none" is an answer - the engine says this format carries no video - while a missing name is not
 * an answer at all. The card required a codec name before it would place a format in either list,
 * so both of those landed in neither: the AUDIO group stayed empty and said "No audio for this
 * link" about a real audio file, and the Tags chip lives inside that group, so it never rendered.
 *
 * So: an explicit "none" is believed, a named codec decides when it is there, and when nothing is
 * named the extension decides. A direct video link had the same hole and is fixed by the same rule.
 */
object FormatKinds {

    private val AUDIO_CONTAINERS = setOf(
        "m4a", "mp3", "opus", "ogg", "oga", "flac", "wav", "aac", "wma", "mka", "weba", "aiff", "alac"
    )

    fun isAudio(format: Format): Boolean {
        if (format.acodec.equals("none", true)) return false
        if (format.vcodec.equals("none", true)) return true
        if (format.acodec.isNotBlank()) return format.vcodec.isBlank()
        // nothing named: a file behind a direct link, judged by its extension
        return format.vcodec.isBlank() && isAudioContainer(format.container)
    }

    fun isVideo(format: Format): Boolean {
        if (format.vcodec.equals("none", true)) return false
        if (format.vcodec.isNotBlank()) return true
        if (format.acodec.isNotBlank()) return false
        return !isAudioContainer(format.container)
    }

    fun isAudioContainer(container: String?): Boolean {
        val extension = container?.trim()?.lowercase() ?: return false
        return extension in AUDIO_CONTAINERS
    }
}
