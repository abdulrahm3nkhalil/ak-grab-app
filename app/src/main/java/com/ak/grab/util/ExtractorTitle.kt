package com.ak.grab.util

/**
 * The entry number yt-dlp's generic extractor puts in a title.
 *
 * When a page offers more than one media candidate - the page itself and the player embedded in it,
 * which is what a "watch it here" link looks like - the generic extractor builds one entry per
 * candidate and numbers their titles: "Some Video (1)", "Some Video (2)". A download is named after
 * that title, so a file saved from such a page lands as "Some Video (1).mp4" even on an empty
 * folder, where the number reads as a duplicate the app invented.
 *
 * Only entries the generic extractor built are touched: their ids are "page" and "page-<n>". A real
 * title that ends in a number, "Live at Wembley (2008)", belongs to an extractor with a real id and
 * is left exactly as it is.
 */
object ExtractorTitle {

    private val GENERIC_PAGE_ID = Regex("""page(-\d+)?""")

    /** " (1)" at the end of a title, with the space the extractor puts before it. */
    private val ENTRY_NUMBER = Regex("""\s*\(\d+\)$""")

    private val ID_FIELD = Regex("\"id\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
    private val TITLE_FIELD = Regex("\"title\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")

    /**
     * The title without the extractor's entry number, for an entry the generic extractor built.
     * Every other title comes back unchanged.
     */
    fun stripEntryNumber(title: String, id: String?): String {
        if (id.isNullOrBlank() || !GENERIC_PAGE_ID.matches(id)) return title
        val stripped = title.replace(ENTRY_NUMBER, "")
        return stripped.ifBlank { title }
    }

    /**
     * The same correction applied to an info json the app has already written, so a download that
     * loads it with --load-info-json is named from the corrected title rather than the numbered one.
     *
     * Textual on purpose: the file belongs to yt-dlp and only that one value is rewritten, so
     * everything else stays byte for byte what the engine wrote. Returns the corrected text, or
     * null when there is nothing to correct.
     */
    fun cleanInfoJson(raw: String): String? {
        val fromGenericPage = ID_FIELD.findAll(raw).any { GENERIC_PAGE_ID.matches(it.groupValues[1]) }
        if (!fromGenericPage) return null

        val titleField = TITLE_FIELD.find(raw) ?: return null
        val titleGroup = titleField.groups[1] ?: return null
        // the value as it sits in the file, still escaped: a digit and a bracket are never escaped,
        // so the number can be matched as written
        val escapedTitle = titleGroup.value
        val stripped = escapedTitle.replace(ENTRY_NUMBER, "")
        if (stripped == escapedTitle || stripped.isBlank()) return null

        return raw.replaceRange(titleGroup.range, stripped)
    }
}
