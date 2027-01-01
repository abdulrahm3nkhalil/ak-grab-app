package com.ak.grab.util

/**
 * The name a download gets, from metadata that is sometimes a caption rather than a title.
 *
 * A TikTok link's title is its caption: "4.2K views - 688 reactions | the actual caption #foryoupage
 * #viral". The file in Movies/AK Grab was named after all of it and the finished notification read
 * it out, so a folder of downloads was a folder of engagement lines. This cuts the engagement part
 * off the front, drops the trailing hashtag run, and leaves a name a person can read - or, when
 * nothing readable is left, the platform and the id, which is at least findable.
 *
 * It is deliberately conservative: a title that does not start with a count and a separator comes
 * back unchanged, so an ordinary video title is never touched.
 */
object AkCaption {

    /** "4.2K views", "688 reactions", "1,234 likes" - a count, a word for it, at the very start. */
    private val ENGAGEMENT = Regex(
        """^\s*[\d.,]+\s*[km]?\s*(views?|likes?|reactions?|comments?|shares?|plays?)\b""",
        RegexOption.IGNORE_CASE
    )

    private val SEPARATORS = "·•|–—-:"

    /** A long caption cannot become a 200 character file name. */
    private const val MAX_LENGTH = 80

    /** How far after the count a separator still counts as part of the engagement line. */
    private const val SEPARATOR_WINDOW = 40

    private val TRAILING_HASHTAGS = Regex("""(\s*#\S+)+\s*$""")
    private val WHITESPACE_RUN = Regex("""\s+""")

    /**
     * [raw] with the engagement prefix and the trailing hashtags removed, or null when there is
     * nothing to work with. [platform] and [id] are the fallback when the caption was all there was.
     */
    fun clean(raw: String?, platform: String? = null, id: String? = null): String? {
        val original = raw?.trim().orEmpty()
        if (original.isEmpty()) return null
        var s = original
        // whether anything was actually cut. An ordinary title is not touched at all - not trimmed,
        // not capped - so a long, real title keeps the name it always had. Only a caption that gave
        // something up gets the length cap, which is what the cap is for.
        var cut = false

        // every leading engagement segment, not just the first: the line is often
        // "4.2K views · 688 reactions | caption", and one cut would leave the second count
        var guard = 0
        while (guard < 6) {
            guard++
            val match = ENGAGEMENT.find(s) ?: break
            val rest = s.substring(match.range.last + 1)
            val separator = rest.indexOfFirst { it in SEPARATORS }
            if (separator < 0 || separator > SEPARATOR_WINDOW) break
            s = rest.substring(separator + 1)
            cut = true
        }

        s = s.replace(WHITESPACE_RUN, " ").trim()
        // the hashtags go before the leading trim: a caption that is nothing but hashtags has to come
        // out empty and fall back, and trimming the first '#' first would leave a word behind
        val withoutTags = s.replace(TRAILING_HASHTAGS, "")
        if (withoutTags != s) cut = true
        s = withoutTags
        // leading emoji, separators and spaces: whatever is not a letter or a digit
        val trimmed = s.trimStart { !it.isLetterOrDigit() }
        if (trimmed != s) cut = true
        s = trimmed.trim().trimEnd { it in SEPARATORS || it == ' ' }

        if (!cut) return original

        if (s.length < 2) {
            val fallback = listOfNotNull(
                platform?.trim()?.takeIf { it.isNotEmpty() },
                id?.trim()?.takeIf { it.isNotEmpty() }
            ).joinToString(" ")
            s = fallback
        }
        if (s.isBlank()) return original
        return if (s.length > MAX_LENGTH) s.take(MAX_LENGTH).trim() else s
    }

    private val ID_FIELD = Regex("\"id\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
    private val TITLE_FIELD = Regex("\"title\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
    private val DOMAIN_FIELD = Regex("\"extractor_key\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")

    /**
     * The same correction applied to an info json the app has already written, which the download
     * reads back with --load-info-json: the name a file is given comes from that file's title, so a
     * caption has to be corrected there too and not only in what the card shows.
     *
     * Textual on purpose, the same way [ExtractorTitle.cleanInfoJson] is: the file belongs to
     * yt-dlp, and only that one value is rewritten. Returns null when nothing changes.
     */
    fun cleanInfoJson(raw: String): String? {
        val titleField = TITLE_FIELD.find(raw) ?: return null
        val titleGroup = titleField.groups[1] ?: return null
        val id = ID_FIELD.find(raw)?.groups?.get(1)?.value
        val platform = DOMAIN_FIELD.find(raw)?.groups?.get(1)?.value
        val cleaned = clean(titleGroup.value, platform, id) ?: return null
        if (cleaned == titleGroup.value) return null
        return raw.replaceRange(titleGroup.range, cleaned)
    }
}
