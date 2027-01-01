package com.ak.grab.util

/**
 * What a failed link says to the person holding the phone.
 *
 * The sheet used to print whatever the engine threw, which is a wall of yt-dlp output ending in a
 * traceback. A friend of his pasted a Facebook link, got that, and could not tell him what happened.
 * The raw text is still the record - it is logged, with the stage, so it can be retrieved - but what
 * the screen shows is one sentence a person can repeat back: private, needs a sign-in, not available
 * here, not a video, or the site refused.
 */
object AkError {

    private val RULES: List<Pair<Regex, String>> = listOf(
        Regex("""private video|this video is private|video is private""", RegexOption.IGNORE_CASE) to
            "This video is private, so only the person who posted it can open it.",
        Regex("""sign in to confirm your age|age[- ]restricted|confirm your age""", RegexOption.IGNORE_CASE) to
            "This video needs an age check, and the app cannot sign in to do it.",
        Regex("""login required|sign in to|requires? authentication|account is private|log ?in""", RegexOption.IGNORE_CASE) to
            "This video needs a sign-in, and the app has no account on that site.",
        Regex("""unsupported url|is not a valid url|no video formats found|unable to extract""", RegexOption.IGNORE_CASE) to
            "This link is not a video the app can download.",
        Regex("""not available in your country|geo[- ]?restricted|blocked it in your country""", RegexOption.IGNORE_CASE) to
            "This video is not available in your country.",
        Regex("""has been removed|no longer available|video unavailable|this video is unavailable|deleted""", RegexOption.IGNORE_CASE) to
            "This video is no longer there.",
        Regex("""http error 404|not found""", RegexOption.IGNORE_CASE) to
            "The link was not found. Check that it still opens in a browser.",
        Regex("""http error 40[13]|forbidden""", RegexOption.IGNORE_CASE) to
            "The site refused the request. It may need a sign-in or may be blocking the app.",
        Regex("""timed out|timeout|unable to download|connection|network""", RegexOption.IGNORE_CASE) to
            "The site did not answer in time. Check the connection and try again."
    )

    /** The first line of a raw engine message, without the traceback under it. */
    fun firstLine(raw: String?): String =
        raw.orEmpty().lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() }.orEmpty()

    /**
     * One sentence for the screen. [stage] is what the app was doing when it failed - "formats" or
     * "download" - and it is part of the sentence only when the message itself says nothing useful.
     */
    fun human(raw: String?, stage: String = "formats"): String {
        val line = firstLine(raw)
        if (line.isEmpty()) return if (stage == "download") {
            "The download could not start. Nothing was saved."
        } else {
            "The link could not be read. Nothing was downloaded."
        }
        RULES.firstOrNull { it.first.containsMatchIn(line) }?.let { return it.second }
        // nothing recognised: the first line, shortened, so it is at least a sentence rather than a
        // traceback - and never the stack frames under it
        val trimmed = line.take(160).trim()
        return if (stage == "download") "The download could not start: $trimmed" else "The link could not be read: $trimmed"
    }
}
