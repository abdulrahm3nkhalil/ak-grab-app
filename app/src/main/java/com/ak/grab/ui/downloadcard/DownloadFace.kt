package com.ak.grab.ui.downloadcard

import android.content.Context
import android.text.format.Formatter
import android.view.LayoutInflater
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import com.ak.grab.R
import com.ak.grab.database.models.Format


/**
 * The face of the share panel: what the item is, three choices, and the way into everything else.
 *
 * The fields a person sets (file name, folder, container) are not here; they live behind More
 * options. This draws the same format rows the picker uses, so the selected state and the size
 * text mean the same thing wherever they appear.
 */
object DownloadFace {

    fun videoFormats(formats: List<Format>): List<Format> =
        formats.filter { it.vcodec.isNotBlank() && !it.vcodec.equals("none", true) }

    fun audioFormats(formats: List<Format>): List<Format> =
        formats.filter {
            it.acodec.isNotBlank() && !it.acodec.equals("none", true) &&
                (it.vcodec.isBlank() || it.vcodec.equals("none", true))
        }

    /** A label a person reads, not a format id. */
    fun label(format: Format?): String {
        if (format == null) return "Auto"
        val height = format.height ?: 0
        return when {
            height > 0 -> "${height}p"
            format.format_note.isNotBlank() -> format.format_note
            format.container.isNotBlank() -> format.container.uppercase()
            else -> format.format_id
        }
    }

    /**
     * The line under a quality: the size, and for an audio-only row the bitrate in front of it.
     *
     * The bitrate used to be printed from asr, which is a sample rate in yt-dlp and is empty for
     * most links, so every row read "· kbps" with nothing in front of the unit. The render has no
     * bitrate on a video row at all, and on audio it is a real number before the size.
     */
    private fun meta(context: Context, format: Format?): String {
        if (format == null) return ""
        val parts = mutableListOf<String>()
        val audioOnly = (format.vcodec.isBlank() || format.vcodec.equals("none", true)) &&
            format.acodec.isNotBlank() && !format.acodec.equals("none", true)
        if (audioOnly) {
            val kbps = format.tbr?.trim()?.toDoubleOrNull()?.toInt() ?: 0
            if (kbps > 0) parts.add("$kbps kbps")
        }
        if (format.filesize > 0) {
            parts.add(Formatter.formatShortFileSize(context, format.filesize))
        }
        return parts.joinToString(" · ")
    }

    /**
     * Draws the three sections. [selectedId] is the format currently chosen; [onSelect] receives
     * the format a person tapped, or null for the Auto and best row.
     */
    fun render(
        context: Context,
        container: LinearLayout,
        formats: List<Format>,
        autoFormat: Format?,
        selectedId: String?,
        loading: Boolean = false,
        error: String? = null,
        removeAudio: Boolean = false,
        onLoad: () -> Unit = {},
        onSelect: (Format?) -> Unit
    ) {
        container.removeAllViews()
        val inflater = LayoutInflater.from(context)

        sectionHeader(context, container, context.getString(R.string.ak_group_auto_best))
        val autoSelected = autoFormat?.format_id == selectedId || selectedId == null
        container.addView(
            row(
                context,
                inflater,
                "Video with audio, best available",
                if (autoSelected) "selected" else "",
                autoSelected,
                highlight = true
            ) { onSelect(null) }
        )

        // The quality ladder is on the panel before any engine work, so the shape is there on the
        // first frame and nothing waits on a tap. The rows carry the qualities a link can
        // plausibly have with no sizes yet; when the formats arrive the same rows take real sizes,
        // a quality the link cannot produce is dropped instead of sitting there pretending, and
        // anything above the ladder is added.
        sectionHeader(context, container, context.getString(R.string.ak_group_video))
        // A VIDEO tile asks the engine for video+audio and lands with sound; with remove-audio on
        // it asks for the video stream alone and lands silent. Nothing else on this screen says so,
        // and the heading cannot: the tiles are the same tiles either way.
        if (removeAudio) note(context, container, context.getString(R.string.no_audio))
        addLadder(
            context,
            inflater,
            container,
            ladder(videoFormats(formats), formats.isEmpty()),
            selectedId,
            onSelect
        )

        val audio = audioFormats(formats)
        sectionHeader(context, container, context.getString(R.string.ak_group_audio))
        when {
            audio.isNotEmpty() -> addPairs(context, inflater, container, audio, selectedId, onSelect)
            formats.isEmpty() -> container.addView(
                row(context, inflater, "Audio", if (error != null) error else "…", false, onClick = onLoad)
            )
            else -> container.addView(
                row(context, inflater, "No audio for this link", "", false, onClick = onLoad)
            )
        }
    }

    /** The qualities a person expects to see, best first, before a link has told us anything. */
    private val ladderHeights = listOf(1080, 720, 480, 360)

    /**
     * Pairs each height with the format that can produce it. With no formats yet, every ladder
     * height is present with no format behind it; once the formats are in, only heights the link
     * actually has survive, plus any height above the ladder.
     */
    private fun ladder(video: List<Format>, pending: Boolean): List<Pair<String, Format?>> {
        if (pending) return ladderHeights.map { "${it}p" to null }
        val byHeight = video
            .filter { (it.height ?: 0) > 0 }
            .groupBy { it.height!! }
            .mapValues { (_, list) -> list.maxByOrNull { it.filesize } }
        if (byHeight.isEmpty()) {
            // a direct file link comes back as one format with no height at all; dropping it
            // would leave the section empty, so it is shown under its own name instead
            return video.map { label(it) to it }
        }
        return (byHeight.keys + ladderHeights).distinct().sortedDescending().mapNotNull { height ->
            byHeight[height]?.let { "${height}p" to it }
        }
    }

    private fun addLadder(
        context: Context,
        inflater: LayoutInflater,
        container: LinearLayout,
        entries: List<Pair<String, Format?>>,
        selectedId: String?,
        onSelect: (Format?) -> Unit
    ) {
        entries.chunked(2).forEach { pair ->
            val line = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                )
            }
            pair.forEach { (title, format) ->
                val cell = row(
                    context,
                    inflater,
                    title,
                    format?.let { meta(context, it) } ?: "…",
                    format != null && format.format_id == selectedId
                ) { format?.let { onSelect(it) } }
                line.addView(cell, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = (7 * context.resources.displayMetrics.density).toInt()
                })
            }
            if (pair.size == 1) {
                line.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
            }
            container.addView(line)
        }
    }

    private fun addPairs(
        context: Context,
        inflater: LayoutInflater,
        container: LinearLayout,
        formats: List<Format>,
        selectedId: String?,
        onSelect: (Format?) -> Unit
    ) {
        formats.chunked(2).forEach { pair ->
            val line = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                )
            }
            pair.forEach { format ->
                val cell = row(context, inflater, label(format), meta(context, format), format.format_id == selectedId) {
                    onSelect(format)
                }
                line.addView(cell, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = (7 * context.resources.displayMetrics.density).toInt()
                })
            }
            if (pair.size == 1) {
                line.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
            }
            container.addView(line)
        }
    }

    /** A quiet line under a section label, the same muted face the rows use for their meta. */
    private fun sectionSubtitle(context: Context, container: LinearLayout, text: String) {
        val line = TextView(context).apply {
            this.text = text
            setTextColor(androidx.core.content.ContextCompat.getColor(context, R.color.ak_dim))
            textSize = 10f
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = (7 * context.resources.displayMetrics.density).toInt() }
        }
        container.addView(line)
    }

    /**
     * A line under a heading that qualifies what the tiles under it will produce. Small and dim,
     * so it reads as a note on the section rather than as another choice.
     */
    private fun note(context: Context, container: LinearLayout, text: String) {
        val line = TextView(context).apply {
            this.text = text
            setTextColor(androidx.core.content.ContextCompat.getColor(context, R.color.ak_dim))
            textSize = 10f
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = (6 * context.resources.displayMetrics.density).toInt()
            }
        }
        container.addView(line)
    }

    private fun sectionHeader(context: Context, container: LinearLayout, text: String) {
        val header = TextView(context).apply {
            this.text = text
            setTextColor(androidx.core.content.ContextCompat.getColor(context, R.color.ak_yellow))
            textSize = 10f
            letterSpacing = 0.11f
            typeface = androidx.core.content.res.ResourcesCompat.getFont(context, R.font.ak_pixel)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = (12 * context.resources.displayMetrics.density).toInt()
                bottomMargin = (7 * context.resources.displayMetrics.density).toInt()
            }
        }
        container.addView(header)
    }

    private fun row(
        context: Context,
        inflater: LayoutInflater,
        title: String,
        subtitle: String,
        selected: Boolean,
        highlight: Boolean = false,
        onClick: () -> Unit
    ): LinearLayout {
        val card = inflater.inflate(R.layout.face_format_row, null, false) as LinearLayout
        card.findViewById<TextView>(R.id.face_row_title).apply {
            text = title
            if (highlight) {
                setTextColor(androidx.core.content.ContextCompat.getColor(context, R.color.ak_yellow))
                textSize = 12.5f
                // the render's Auto row is a little taller and rounder than a grid cell
                card.setBackgroundResource(R.drawable.bg_face_auto)
                val h = (12 * context.resources.displayMetrics.density).toInt()
                val v = (11 * context.resources.displayMetrics.density).toInt()
                card.setPadding(h, v, h, v)
            }
        }
        val meta = card.findViewById<TextView>(R.id.face_row_meta)
        if (subtitle.isBlank()) {
            meta.visibility = View.GONE
        } else {
            meta.text = subtitle
        }
        card.isSelected = selected
        card.setOnClickListener { onClick() }
        card.layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = (7 * context.resources.displayMetrics.density).toInt() }
        return card
    }
}
