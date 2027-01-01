package com.ak.grab.util.extractors

import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlin.math.abs

/**
 * The second lyrics source: lrc.red.
 *
 * lrclib stays first because it is the one with synced lyrics and the one that already works. This is
 * for the tracks lrclib does not have, which is most of what a person notices: the song is well known,
 * the screen says nothing.
 *
 * Two endpoints, both verified against the live service before this was written:
 *  - `https://lrc.red/search.json?q=<artist title>` answers `{"hits":[{isrc,title,artist,album,duration}]}`
 *  - `https://lrc.red/s/<ISRC>.ttml` answers TTML, line-synced with word-level spans
 *
 * Matching is stricter than lrclib's, not looser, because this source has no `get` endpoint to confirm
 * a single answer: the artist has to agree, and the duration has to sit inside the same five seconds
 * the lrclib path uses. A plain-text fallback is not offered here - a TTML file that cannot be parsed
 * into timed lines is treated as no lyrics, rather than as a different kind of answer.
 */
object LrcRedUtil {

    private const val BASE = "https://lrc.red"
    private const val DURATION_TOLERANCE = 5

    /** One search hit: enough to match on and to fetch by. */
    data class Hit(
        val isrc: String,
        val title: String,
        val artist: String,
        val album: String,
        val durationSec: Int
    )

    private val lineStamp = Regex(
        """<p[^>]*\bbegin="(\d+):(\d+(?:\.\d+)?)"[^>]*>(.*?)</p>""",
        setOf(RegexOption.DOT_MATCHES_ALL)
    )
    private val anyTag = Regex("<[^>]+>")

    private fun get(url: String): String? {
        var lastError: IOException? = null
        repeat(3) { attempt ->
            val conn = URL(url).openConnection() as HttpURLConnection
            try {
                conn.setRequestProperty(
                    "User-Agent",
                    "AK Grab (https://github.com/abdulrahm3nkhalil/ak-grab-app)"
                )
                conn.connectTimeout = 8000
                conn.readTimeout = 10000
                when (val code = conn.responseCode) {
                    200 -> return conn.inputStream.bufferedReader().use { it.readText() }
                    404 -> return null
                    in setOf(429, 500, 502, 503, 504) -> lastError = IOException("HTTP $code")
                    else -> return null
                }
            } catch (e: IOException) {
                lastError = e
            } finally {
                conn.disconnect()
            }
            if (attempt < 2) Thread.sleep(500L * (attempt + 1))
        }
        if (lastError != null) throw lastError!!
        return null
    }

    fun search(query: String): List<Hit> {
        if (query.isBlank()) return emptyList()
        val body = get("$BASE/search.json?q=${URLEncoder.encode(query, "UTF-8")}") ?: return emptyList()
        val hits = JSONObject(body).optJSONArray("hits") ?: return emptyList()
        return (0 until hits.length()).mapNotNull { i ->
            val o = hits.optJSONObject(i) ?: return@mapNotNull null
            val isrc = o.optString("isrc").trim().uppercase()
            if (isrc.isBlank()) return@mapNotNull null
            Hit(
                isrc = isrc,
                title = o.optString("title"),
                artist = o.optString("artist"),
                album = o.optString("album"),
                durationSec = o.optDouble("duration", 0.0).toInt()
            )
        }
    }

    /** The timed lines out of a TTML file, or nothing when it carries no timing at all. */
    fun parseTtml(ttml: String?): List<LrcLibUtil.LrcLine> {
        if (ttml.isNullOrBlank()) return emptyList()
        val lines = mutableListOf<LrcLibUtil.LrcLine>()
        lineStamp.findAll(ttml).forEach { m ->
            val minutes = m.groupValues[1].toLongOrNull() ?: return@forEach
            val seconds = m.groupValues[2].toDoubleOrNull() ?: return@forEach
            val text = anyTag.replace(m.groupValues[3], " ")
                .replace(Regex("\\s+"), " ")
                .trim()
            if (text.isNotEmpty()) {
                // minutes are minutes: (m * 60 + s) * 1000, not m * 60 + s * 1000, which read 1:04.5
                // as 64560 ms
                lines.add(LrcLibUtil.LrcLine(((minutes * 60.0 + seconds) * 1000).toLong(), text))
            }
        }
        return lines.sortedBy { it.timeMs }
    }

    /**
     * The best hit for this track, then its lyrics. Null means "nothing here", never "something
     * approximate": a wrong song's lyrics under a person's track is worse than no lyrics.
     */
    fun find(track: String, artist: String, durationSec: Int): LrcLibUtil.Lyrics? {
        if (track.isBlank()) return null
        val cleanTrack = track.trim()
        val query = listOf(artist.trim(), cleanTrack).filter { it.isNotBlank() }.joinToString(" ")
        val candidates = search(query)
            .filter { artist.isBlank() || it.artist.equals(artist.trim(), ignoreCase = true) }
            // The title has to agree as well. Checking only the artist and the length matched the wrong
            // song on the live service: "Amr Diab - Tamally Maak" came back with a different track of
            // his that happens to be the same length. A wrong song's lyrics under a person's track is
            // worse than none, so this is stricter than lrclib's matching on purpose.
            .filter { titleAgrees(cleanTrack, it.title) }
            .filter { durationSec <= 0 || abs(it.durationSec - durationSec) <= DURATION_TOLERANCE }
        val best = candidates.minByOrNull { abs(it.durationSec - durationSec) } ?: return null
        val synced = parseTtml(get("$BASE/s/${best.isrc}.ttml")) ?: return null
        if (synced.isEmpty()) return null
        return LrcLibUtil.Lyrics(
            // no id to come back by: this source is found by matching, and a re-open simply matches
            // again. Storing a made-up id here would send the next open to lrclib with it.
            id = 0,
            trackName = best.title,
            artistName = best.artist,
            albumName = best.album,
            durationSec = best.durationSec,
            synced = synced,
            plain = synced.joinToString("\n") { it.text },
            provider = PROVIDER
        )
    }

    /** Case, punctuation and bracketed suffixes aside, do these name the same song? */
    private val VERSION_WORDS = setOf(
        "acoustic", "live", "remix", "remaster", "remastered", "version", "edit", "demo",
        "instrumental", "radio", "extended", "feat", "ft", "mono", "stereo", "deluxe"
    )

    internal fun titleAgrees(wanted: String, got: String): Boolean {
        fun norm(v: String) = v.lowercase()
            // an apostrophe joins a word rather than splitting it: "don't" and "dont" are one title
            .replace(Regex("['\u2019`]"), "")
            .replace(Regex("\\([^)]*\\)|\\[[^]]*]"), " ")
            .replace(Regex("[^\\p{L}\\p{N} ]"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
        val a = norm(wanted)
        val b = norm(got)
        if (a.isEmpty() || b.isEmpty()) return false
        if (a == b) return true
        // A hit may carry a version after the name - "creep remastered", "creep live" - and that is
        // the same song. Anything else after the name is a different song: "love" and "love story"
        // are not the same track, so the extra words have to be version words rather than a title.
        fun sameWithVersion(base: String, longer: String): Boolean {
            if (base.length < 4 || !longer.startsWith("$base ")) return false
            val extra = longer.removePrefix("$base ").trim().split(" ").filter { it.isNotBlank() }
            if (extra.isEmpty()) return false
            return extra.first() in VERSION_WORDS
        }
        return sameWithVersion(a, b) || sameWithVersion(b, a)
    }

    const val PROVIDER = "lrc.red"
}
