package com.ak.grab.database.enums

import android.text.InputType
import androidx.annotation.StringRes
import com.ak.grab.R
import com.ak.grab.database.models.DownloadItem
import com.google.gson.JsonArray
import com.google.gson.JsonObject

private val AUDIO = setOf(DownloadType.audio)
private val VIDEO = setOf(DownloadType.video)
private val BOTH = setOf(DownloadType.audio, DownloadType.video)

/**
 * The tags a person can edit before a download runs.
 *
 * [key] is the ffmpeg tag name. It is written through a yt-dlp field called meta_<key>, which
 * --embed-metadata turns into a real tag in the file. Title and artist are not here: they are
 * DownloadItem fields, edited in the same card, and the command builder already writes them.
 *
 * An empty value turns a tag off: it is written empty, which removes it from the file.
 */
enum class MetadataTag(
    val key: String,
    @StringRes val label: Int,
    /** yt-dlp fields used to prefill the field; the first one that has a value wins */
    val sources: List<String>,
    val types: Set<DownloadType>,
    val inputType: Int = InputType.TYPE_CLASS_TEXT,
    /** short values share a row in the sheet */
    val short: Boolean = false
) {
    ALBUM("album", R.string.metadata_album, listOf("album", "playlist_title", "playlist"), AUDIO),
    ALBUM_ARTIST(
        "album_artist", R.string.metadata_album_artist,
        listOf("album_artist", "album_artists", "playlist_uploader"), AUDIO
    ),
    TRACK("track", R.string.metadata_track, listOf("track_number", "playlist_index"), AUDIO, short = true),
    DISC("disc", R.string.metadata_disc, listOf("disc_number"), AUDIO, short = true),
    COMPOSER("composer", R.string.metadata_composer, listOf("composer", "composers"), AUDIO),
    SHOW("show", R.string.metadata_show, listOf("series"), VIDEO),
    SEASON(
        "season_number", R.string.metadata_season, listOf("season_number"), VIDEO,
        inputType = InputType.TYPE_CLASS_NUMBER, short = true
    ),
    EPISODE_NUMBER(
        "episode_sort", R.string.metadata_episode_number, listOf("episode_number"), VIDEO,
        inputType = InputType.TYPE_CLASS_NUMBER, short = true
    ),
    EPISODE("episode_id", R.string.metadata_episode, listOf("episode", "episode_id"), VIDEO),
    YEAR("date", R.string.metadata_year, listOf("release_year", "release_date", "upload_date"), BOTH, short = true),
    GENRE("genre", R.string.metadata_genre, listOf("genre", "genres", "categories"), BOTH, short = true),
    LANGUAGE("language", R.string.metadata_language, listOf("language"), BOTH, short = true),
    NETWORK("network", R.string.metadata_network, listOf("channel"), VIDEO),
    KEYWORDS("keywords", R.string.metadata_keywords, listOf("tags"), VIDEO);

    companion object {
        /** The tags this type of download carries, in the order the sheet shows them */
        fun forType(type: DownloadType) = entries.filter { type in it.types }

        /** Where this item keeps its tags, null for types that do not embed them */
        fun tagsOf(item: DownloadItem): HashMap<String, String>? = when (item.type) {
            DownloadType.audio -> item.audioPreferences.metadataTags
            DownloadType.video -> item.videoPreferences.metadataTags
            else -> null
        }

        /** Values every item agrees on, so one item's value is never shown as if it were everyone's */
        fun commonValues(all: List<Map<String, String>>): Map<String, String> =
            all.firstOrNull().orEmpty().filter { (key, value) -> all.all { it[key] == value } }

        /**
         * Writes only the fields that changed while the sheet was open, so untouched fields keep
         * each item's own value. In [current] null means "leave it alone" - the field was empty
         * when the sheet opened and nobody typed in it - and empty means "remove this tag".
         * Returns false when nothing changed.
         */
        fun applyEdits(
            all: List<MutableMap<String, String>>,
            initial: Map<String, String>,
            current: Map<String, String?>
        ): Boolean {
            val edits = current.filter { (key, text) -> text != initial[key] }
            all.forEach { tags ->
                edits.forEach { (key, text) -> if (text != null) tags[key] = text }
            }
            return edits.isNotEmpty()
        }

        /**
         * What the sheet's fields mean when Save is pressed.
         *
         * A field with text means that text. A field the person emptied is an explicit clear when it
         * held something while the sheet was open - when the sheet opened, or after Fill from the
         * link wrote into it - because that is what the sheet promises the person clearing it. A
         * field that was empty the whole time is no edit at all, so the site keeps its own tag.
         *
         * [opened] is what each field held when the sheet opened, [filled] the tags Fill from the
         * link wrote into, and [fields] what every field holds now.
         */
        fun editsFromSheet(
            opened: Map<String, String>,
            filled: Set<String>,
            fields: Map<String, String>
        ): Map<String, String?> = fields.mapValues { (key, text) ->
            when {
                text.isNotEmpty() -> text
                !opened[key].isNullOrBlank() || key in filled -> ""
                else -> null
            }
        }

        /** Only the fields autofill reads, because the full info dict can be megabytes */
        fun printTemplate() = "%(.{${entries.flatMap { it.sources }.distinct().joinToString(",")}})j"

        /** Values to prefill, by tag key, from the output of [printTemplate] */
        fun pickValues(json: JsonObject, type: DownloadType): Map<String, String> =
            forType(type).mapNotNull { tag ->
                tag.sources.firstNotNullOfOrNull { source -> readValue(json, source) }
                    ?.let { tag.key to formatValue(tag, it) }
            }.toMap()

        /**
         * The --parse-metadata arguments for a set of edits, in a stable order.
         * A key that is absent is left to the site; a key with an empty value is cleared.
         */
        fun parseMetadataArgs(tags: Map<String, String>, type: DownloadType): List<String> =
            forType(type).mapNotNull { tag ->
                when (val value = tags[tag.key]) {
                    null -> null
                    "" -> disableArg(tag.key)
                    else -> value.trim().ifEmpty { null }?.let { toParseMetadataArg(tag.key, it) }
                }
            }

        /** Sets meta_<key> to the given literal, see [setFieldArg] */
        fun toParseMetadataArg(key: String, value: String) = setFieldArg("meta_$key", value)

        /** Sets meta_<key> to nothing, which makes yt-dlp write the tag empty and ffmpeg drop it */
        fun disableArg(key: String) = " :(?s)^ (?P<meta_$key>)$"

        /**
         * A --parse-metadata argument that sets [field] to a literal [value].
         *
         * yt-dlp splits the argument at the first colon that is not escaped, then applies the right
         * side as a regex to the left side and keeps its named groups. So the value is escaped for
         * both halves: ':' becomes '\:' (otherwise the value is cut in two), '%' is doubled (the
         * left side is a format string), and the regex is anchored so a value with spaces or a
         * second colon is captured whole. Verified against yt-dlp 2026.10.21: "AC/DC: Live",
         * "100% (title) test" and "Back\slash" all come out of the file exactly as typed.
         *
         * The (?s) flag has to come before the anchor. Python 3.11 and later reject a global flag
         * that is not at the start of the expression ("global flags not at the start of the
         * expression at position 1"), and the engine on the phone runs Python 3.14: with the flag
         * after the ^, every download with a tag died on yt-dlp's own argument validation.
         */
        fun setFieldArg(field: String, value: String): String {
            // a trailing backslash would escape the separator we add and break the whole command
            val from = " " + value.trimEnd('\\').replace("%", "%%").replace(":", "\\:")
            return "$from:(?s)^ (?P<$field>.*)$"
        }

        private fun readValue(json: JsonObject, source: String): String? {
            val element = json.get(source) ?: return null
            val value = when {
                element.isJsonPrimitive -> element.asString
                element is JsonArray -> element.filter { it.isJsonPrimitive }.joinToString(", ") { it.asString }
                else -> ""
            }
            return value.trim().ifEmpty { null }
        }

        private fun formatValue(tag: MetadataTag, value: String): String = when (tag) {
            YEAR -> if (value.matches(Regex("\\d{8}"))) value.take(4) else value
            else -> value
        }
    }
}
