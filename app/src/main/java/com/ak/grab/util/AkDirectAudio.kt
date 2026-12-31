package com.ak.grab.util

import com.ak.grab.database.models.Format

/**
 * Audio only, from a direct media link.
 *
 * `https://host/clip.mp4` is one file with the picture and the sound in it, and yt-dlp's generic
 * extractor says exactly that: one format, a video codec and an audio codec. The panel then offers
 * that file and nothing else, so a person who pasted a direct link to keep the sound has no way to
 * drop the picture - which is most of the reason to paste a direct link at all.
 *
 * This adds the one row that is missing, and nothing else in the pipeline has to learn about it:
 * the row's format id is blank on purpose, because the audio path already turns a blank id into
 * `ba/b` (`YTDLPUtil`, DownloadType.audio), which for a single-file source resolves to the file
 * itself, and the worker already passes `-x` for an audio download.
 *
 * It is deliberately narrow: only a single format, only a URL whose own path names a media file, and
 * only when that one format carries both a video and an audio codec. A page that happens to end in
 * `.mp4` in its query string is not a direct file, and a source that already lists a separate audio
 * format needs nothing from here.
 */
object AkDirectAudio {

    private val AUDIO_EXTENSIONS = setOf("m4a", "mp3", "ogg", "oga", "opus", "wav", "flac")

    private val MEDIA_EXTENSIONS = setOf(
        "mp4", "m4v", "webm", "mkv", "mov", "avi", "flv", "ts",
        "m4a", "mp3", "ogg", "oga", "opus", "wav", "flac"
    )

    fun withAudioRow(formats: ArrayList<Format>, url: String): ArrayList<Format> {
        if (formats.size != 1) return formats
        val only = formats.first()
        if (formats.any { it.format_note.contains("audio", ignoreCase = true) }) return formats
        val extension = extensionOf(url)
        if (extension !in MEDIA_EXTENSIONS) return formats
        if (extension in AUDIO_EXTENSIONS) return formats
        if (only.vcodec.equals("none", ignoreCase = true)) return formats
        // The extractor does not probe a direct file: it reports the codecs as unknown, or as "none",
        // for a file that plainly has both streams. Run 53014304672 and 53024669625 both said "No
        // audio for this link" for a fixture made with a real aac track, and the first version of
        // this check trusted those codecs and so never offered the row. The extension is the only
        // honest signal available, so the row is offered for a direct media file that is not already
        // audio, and a file that really is silent fails its audio download and offers the Retry.

        formats.add(
            Format(
                format_id = "",
                container = "m4a",
                vcodec = "none",
                acodec = only.acodec,
                encoding = only.encoding,
                filesize = only.filesize,
                format_note = "audio",
                fps = only.fps,
                asr = only.asr,
                url = only.url,
                lang = only.lang,
                tbr = only.tbr,
                isFilesizeApprox = only.isFilesizeApprox
            )
        )
        return formats
    }

    private fun extensionOf(url: String): String {
        val path = url.substringBefore('?').substringBefore('#')
        return path.substringAfterLast('.', "").lowercase()
    }
}
