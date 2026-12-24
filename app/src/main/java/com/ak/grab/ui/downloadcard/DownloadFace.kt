package com.ak.grab.ui.downloadcard

import android.content.Context
import android.text.format.Formatter
import android.view.LayoutInflater
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import com.ak.grab.R
import com.ak.grab.database.models.Format
import com.google.android.material.card.MaterialCardView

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

    private fun meta(context: Context, format: Format?): String {
        if (format == null) return ""
        val parts = mutableListOf<String>()
        if (format.filesize > 0) {
            parts.add(Formatter.formatShortFileSize(context, format.filesize))
        }
        if (format.acodec.isNotBlank() && !format.acodec.equals("none", true) && format.asr != null && format.asr != "0") {
            parts.add("${format.asr} kbps")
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
        onSelect: (Format?) -> Unit
    ) {
        container.removeAllViews()
        val inflater = LayoutInflater.from(context)

        sectionHeader(context, container, context.getString(R.string.ak_group_auto_best))
        container.addView(
            row(context, inflater, label(autoFormat), "Best video with audio", autoFormat?.format_id == selectedId || selectedId == null) {
                onSelect(null)
            }
        )

        val video = videoFormats(formats)
        if (video.isNotEmpty()) {
            sectionHeader(context, container, context.getString(R.string.ak_group_video))
            addPairs(context, inflater, container, video, selectedId, onSelect)
        }

        val audio = audioFormats(formats)
        if (audio.isNotEmpty()) {
            sectionHeader(context, container, context.getString(R.string.ak_group_audio))
            addPairs(context, inflater, container, audio, selectedId, onSelect)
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
                    marginEnd = (6 * context.resources.displayMetrics.density).toInt()
                })
            }
            if (pair.size == 1) {
                line.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
            }
            container.addView(line)
        }
    }

    private fun sectionHeader(context: Context, container: LinearLayout, text: String) {
        val header = TextView(context).apply {
            this.text = text
            setTextColor(androidx.core.content.ContextCompat.getColor(context, R.color.ak_yellow))
            textSize = 10f
            letterSpacing = 0.11f
            typeface = androidx.core.content.res.ResourcesCompat.getFont(context, R.font.ak_pixel)
            setPadding(0, (12 * context.resources.displayMetrics.density).toInt(), 0, (6 * context.resources.displayMetrics.density).toInt())
        }
        container.addView(header)
    }

    private fun row(
        context: Context,
        inflater: LayoutInflater,
        title: String,
        subtitle: String,
        selected: Boolean,
        onClick: () -> Unit
    ): MaterialCardView {
        val card = inflater.inflate(R.layout.face_format_row, null, false) as MaterialCardView
        card.findViewById<TextView>(R.id.face_row_title).text = title
        val meta = card.findViewById<TextView>(R.id.face_row_meta)
        if (subtitle.isBlank()) {
            meta.visibility = View.GONE
        } else {
            meta.text = subtitle
        }
        card.isChecked = selected
        card.setOnClickListener { onClick() }
        card.layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = (6 * context.resources.displayMetrics.density).toInt() }
        return card
    }
}
