package com.ak.grab.ui.downloadcard

import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import com.ak.grab.R
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.util.AkMotion
import com.google.android.material.bottomsheet.BottomSheetBehavior
import com.google.android.material.bottomsheet.BottomSheetDialogFragment
import com.google.android.material.dialog.MaterialAlertDialogBuilder

/**
 * The file name screen from file_name_screen.png: what the file will be called, the three parts it
 * is made of, and a line under the card saying the template is still in Settings.
 *
 * The screen edits this download only. The engine fills %(title)s and %(uploader)s from the video's
 * own metadata, so a typed name would never reach the file if it stayed a placeholder: every edit
 * writes the words themselves into the item's template, and the preview above is computed from the
 * same words, so what the card says is what the file gets.
 */
class FileNameBottomSheetDialog(
    private val item: DownloadItem,
    private val listener: Listener
) : BottomSheetDialogFragment() {

    interface Listener {
        /** The item changed; the screen that opened this one refreshes its row. */
        fun onItemChanged(item: DownloadItem)
    }

    private class Row(
        @DrawableRes val icon: Int,
        @StringRes val title: Int,
        val summary: () -> String,
        val onClick: () -> Unit
    )

    private lateinit var preview: TextView
    private lateinit var rowsContainer: LinearLayout
    private val inflated = mutableListOf<Pair<Row, View>>()

    override fun onCreateView(
        inflater: LayoutInflater,
        container: ViewGroup?,
        savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_file_name, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        preview = view.findViewById(R.id.fn_preview)
        rowsContainer = view.findViewById(R.id.fn_rows)
        view.findViewById<View>(R.id.fn_back).setOnClickListener { dismiss() }
        buildRows()
        refresh()
    }

    override fun onStart() {
        super.onStart()
        val sheet = dialog?.findViewById<View>(com.google.android.material.R.id.design_bottom_sheet)
            ?: return
        sheet.layoutParams.height = ViewGroup.LayoutParams.MATCH_PARENT
        BottomSheetBehavior.from(sheet).apply {
            state = BottomSheetBehavior.STATE_EXPANDED
            skipCollapsed = true
            peekHeight = resources.displayMetrics.heightPixels
        }
    }

    private fun rows(): List<Row> = listOf(
        Row(R.drawable.ic_drag_handle, R.string.fn_name, { item.title }) {
            editText(R.string.fn_name, item.title) { value ->
                item.title = value
                applied()
            }
        },
        Row(R.drawable.baseline_person_24, R.string.author, { item.author }) {
            editText(R.string.author, item.author) { value ->
                item.author = value
                applied()
            }
        },
        Row(R.drawable.baseline_video_file_24, R.string.container, { containerSummary() }) {
            pickContainer()
        }
    )

    private fun buildRows() {
        rowsContainer.removeAllViews()
        inflated.clear()
        rows().forEachIndexed { index, row ->
            if (index > 0) {
                rowsContainer.addView(View(requireContext()).apply {
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        (1 * resources.displayMetrics.density).toInt()
                    )
                    setBackgroundColor(requireContext().getColor(R.color.ak_line))
                })
            }
            val rowView = layoutInflater.inflate(R.layout.item_more_option_row, rowsContainer, false)
            rowView.findViewById<ImageView>(R.id.mo_row_icon).setImageResource(row.icon)
            rowView.findViewById<TextView>(R.id.mo_row_title).setText(row.title)
            rowView.findViewById<TextView>(R.id.mo_row_summary).text = row.summary()
            rowView.setOnClickListener { row.onClick() }
            rowView.setOnTouchListener(
                AkMotion.nudgeOnPress(rowView, rowView.findViewById(R.id.mo_row_chevron))
            )
            rowsContainer.addView(rowView)
            inflated += row to rowView
        }
    }

    private fun refresh() {
        preview.text = composedName()
        inflated.forEach { (row, view) ->
            view.findViewById<TextView>(R.id.mo_row_summary).text = row.summary()
        }
    }

    /** The name without its extension: the words the file will actually carry. */
    private fun composedBase(): String {
        val raw = item.title.ifBlank { item.url }
        // an item that has not been resolved yet carries its link as its title; a link is not a name,
        // so the last path segment without its extension is used instead
        val title = if (raw.startsWith("http://") || raw.startsWith("https://")) {
            raw.substringAfterLast('/').substringBeforeLast('.').ifBlank { "download" }
        } else {
            raw
        }
        return if (item.author.isBlank()) title else "${item.author} - $title"
    }

    private fun extension(): String {
        val container = item.container.ifBlank { item.format.container }
        return container.lowercase().ifBlank { "mp4" }
    }

    private fun composedName(): String {
        val ext = extension()
        // the title can already carry the extension ("..._30MB.mp4"), and appending it again is how
        // the first frame of this screen showed "....mp4.mp4"
        val base = composedBase().removeSuffix(".$ext").removeSuffix(".${ext.uppercase()}")
        return "$base.$ext"
    }

    private fun containerSummary(): String = extension().uppercase()

    /**
     * The edit is written into the template as the words themselves: %(title)s would be filled from
     * the video's metadata and would silently ignore what was typed here. A literal percent in the
     * name is escaped so the engine prints it instead of reading it as a placeholder.
     */
    private fun applied() {
        item.customFileNameTemplate = composedBase().replace("%", "%%")
        refresh()
        listener.onItemChanged(item)
    }

    private fun editText(@StringRes title: Int, current: String, onValue: (String) -> Unit) {
        val field = EditText(requireContext()).apply {
            setText(current)
            setSingleLine()
            setPadding(48, 32, 48, 32)
        }
        MaterialAlertDialogBuilder(requireContext())
            .setTitle(title)
            .setView(field)
            .setNegativeButton(R.string.cancel, null)
            .setPositiveButton(R.string.ok) { _, _ -> onValue(field.text.toString().trim()) }
            .show()
    }

    private fun pickContainer() {
        // the containers this item can actually produce, plus the format's own default
        val containers = (item.allFormats.map { it.container } + item.format.container)
            .filter { it.isNotBlank() }
            .distinct()
            .sorted()
        if (containers.isEmpty()) return
        val labels = containers.map { it.uppercase() }.toTypedArray()
        val checked = containers.indexOfFirst { it.equals(item.container, ignoreCase = true) }
        MaterialAlertDialogBuilder(requireContext())
            .setTitle(R.string.container)
            .setSingleChoiceItems(labels, checked) { dialog, which ->
                item.container = containers[which]
                applied()
                dialog.dismiss()
            }
            .setNegativeButton(R.string.cancel, null)
            .show()
    }
}
