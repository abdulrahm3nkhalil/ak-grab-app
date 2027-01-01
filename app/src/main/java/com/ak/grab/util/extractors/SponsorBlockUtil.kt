package com.ak.grab.util.extractors

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest

/**
 * What SponsorBlock would cut out of a video, before the download starts.
 *
 * The app has skipped segments for a while, but the only way to know what it would cut was to look at
 * the file afterwards. This reads the same public service the skipping uses, so a sheet can say
 * "sponsor: 2 cuts, 1:12" while the person is still deciding.
 *
 * The endpoint takes the first four characters of the SHA-256 of the video id and answers every video
 * that shares that prefix, so the filter by id is the client's job - it is not an optimisation, it is
 * the only way to get this video's segments out of the answer. Verified against the live service
 * before this was written: https://sponsor.ajay.app/api/skipSegments/<prefix>?categories=[...]
 */
object SponsorBlockUtil {

    private const val BASE = "https://sponsor.ajay.app/api/skipSegments"

    /** One cut: what it is, and where it starts and ends in seconds. */
    data class Segment(val category: String, val startSec: Double, val endSec: Double) {
        val lengthSec: Double get() = (endSec - startSec).coerceAtLeast(0.0)
    }

    /** What one category would remove: how many cuts and how long they add up to. */
    data class Summary(val cuts: Int, val seconds: Double)

    /**
     * The video id out of a link, for the shapes a person actually pastes. Null for anything else,
     * which is what keeps the preview off a link the service cannot answer for.
     */
    fun videoIdOf(url: String): String? {
        val trimmed = url.trim()
        if (trimmed.isEmpty()) return null
        val patterns = listOf(
            Regex("""(?:youtube\.com/watch\?(?:.*&)?v=)([A-Za-z0-9_-]{11})"""),
            Regex("""youtu\.be/([A-Za-z0-9_-]{11})"""),
            Regex("""youtube\.com/shorts/([A-Za-z0-9_-]{11})"""),
            Regex("""youtube\.com/live/([A-Za-z0-9_-]{11})"""),
            Regex("""music\.youtube\.com/watch\?(?:.*&)?v=([A-Za-z0-9_-]{11})""")
        )
        patterns.forEach { pattern ->
            pattern.find(trimmed)?.groupValues?.get(1)?.let { return it }
        }
        return null
    }

    /** The prefix the service asks for: four hex characters of the id's SHA-256. */
    fun hashPrefix(videoId: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(videoId.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }.take(4)
    }

    /**
     * The segments for this video out of the service's answer, which carries every video that shares
     * the prefix. Pure, so the filtering is testable without a network.
     */
    fun parse(body: String?, videoId: String): List<Segment> {
        if (body.isNullOrBlank() || videoId.isBlank()) return emptyList()
        val root = runCatching { JSONArray(body) }.getOrNull() ?: return emptyList()
        for (i in 0 until root.length()) {
            val video = root.optJSONObject(i) ?: continue
            if (video.optString("videoID") != videoId) continue
            val segments = video.optJSONArray("segments") ?: return emptyList()
            return (0 until segments.length()).mapNotNull { s ->
                val o = segments.optJSONObject(s) ?: return@mapNotNull null
                val range = o.optJSONArray("segment") ?: return@mapNotNull null
                if (range.length() < 2) return@mapNotNull null
                val start = range.optDouble(0, -1.0)
                val end = range.optDouble(1, -1.0)
                if (start < 0.0 || end <= start) return@mapNotNull null
                Segment(o.optString("category"), start, end)
            }.sortedBy { it.startSec }
        }
        return emptyList()
    }

    /** Per-category totals for the categories the person actually selected. */
    fun summarize(segments: List<Segment>, categories: List<String>): Map<String, Summary> {
        val wanted = categories.filter { it.isNotBlank() }.toSet()
        return segments
            .filter { it.category in wanted }
            .groupBy { it.category }
            .mapValues { (_, list) -> Summary(list.size, list.sumOf { it.lengthSec }) }
    }

    /** "1:12" for a number of seconds, so the sheet can say how much would go. */
    fun durationLabel(seconds: Double): String {
        val total = seconds.toLong().coerceAtLeast(0)
        val minutes = total / 60
        val secs = total % 60
        return "$minutes:${secs.toString().padStart(2, '0')}"
    }

    /** Blocking; call from IO. Null means the service did not answer, which is not the same as "no cuts". */
    fun fetch(videoId: String, categories: List<String>): List<Segment>? {
        if (videoId.isBlank()) return null
        val cats = JSONArray(categories).toString()
        val url = "$BASE/${hashPrefix(videoId)}?categories=${URLEncoder.encode(cats, "UTF-8")}"
        repeat(2) { attempt ->
            val conn = URL(url).openConnection() as HttpURLConnection
            try {
                conn.setRequestProperty(
                    "User-Agent",
                    "AK Grab (https://github.com/abdulrahm3nkhalil/ak-grab-app)"
                )
                conn.connectTimeout = 6000
                conn.readTimeout = 8000
                when (val code = conn.responseCode) {
                    200 -> return parse(conn.inputStream.bufferedReader().use { it.readText() }, videoId)
                    // the service answers 404 when nothing at all matches the prefix
                    404 -> return emptyList()
                    in setOf(429, 500, 502, 503, 504) -> Unit
                    else -> return null
                }
            } catch (e: IOException) {
                // a second try, then give up: the sheet can still be shown without a preview
            } finally {
                conn.disconnect()
            }
            if (attempt == 0) Thread.sleep(400)
        }
        return null
    }
}
