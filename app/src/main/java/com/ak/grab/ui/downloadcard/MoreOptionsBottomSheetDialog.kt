package com.ak.grab.ui.downloadcard

import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import com.ak.grab.R
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.util.FileUtil
import com.ak.grab.util.UiUtil
import com.google.android.material.bottomsheet.BottomSheetBehavior
import com.google.android.material.bottomsheet.BottomSheetDialogFragment
import com.google.android.material.button.MaterialButton

/**
 * The More options screen from more_options.png: the six things that can differ per download, each
 * row showing the item's own value, and START DOWNLOAD at the bottom.
 *
 * It is hosted by [DownloadBottomSheetDialog] and never starts a download itself: START DOWNLOAD
 * calls back into the sheet, which runs the one start path, so the queue logic, the duplicate
 * handling and the also-audio branch are not copied here.
 */
class MoreOptionsBottomSheetDialog(
    private val item: DownloadItem,
    private val listener: Listener
) : BottomSheetDialogFragment() {

    interface Listener {
        /** The item changed; the sheet applies it to the group it came from. */
        fun onItemChanged(item: DownloadItem)

        /** START DOWNLOAD: the sheet starts it through its own path. */
        fun onStartDownload()
    }

    private companion object {
        const val DEFAULT_TEMPLATE = "%(uploader).30B - %(title).170B.%(ext)s"
    }

    private class Row(
        @DrawableRes val icon: Int,
        @StringRes val title: Int,
        val summary: () -> String,
        val onClick: () -> Unit
    )

    private lateinit var rowsContainer: LinearLayout
    private lateinit var inflated: MutableList<Pair<Row, View>>

    override fun onCreateView(
        inflater: LayoutInflater,
        container: ViewGroup?,
        savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_more_options, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        // the full height is set in onStart, once the sheet's own view exists: doing it here ran
        // before the dialog had laid out and left the sheet at its peek height, which is why the
        // rows were below the fold on 7cea991 and the dump could not see them

        rowsContainer = view.findViewById(R.id.mo_rows)
        inflated = mutableListOf()

        view.findViewById<View>(R.id.mo_back).setOnClickListener { dismiss() }
        view.findViewById<MaterialButton>(R.id.mo_start_download).setOnClickListener {
            listener.onItemChanged(item)
            listener.onStartDownload()
            dismiss()
        }

        buildRows()
    }

    override fun onStart() {
        super.onStart()
        val sheet = dialog?.findViewById<View>(com.google.android.material.R.id.design_bottom_sheet) ?: return
        sheet.layoutParams.height = ViewGroup.LayoutParams.MATCH_PARENT
        BottomSheetBehavior.from(sheet).apply {
            state = BottomSheetBehavior.STATE_EXPANDED
            skipCollapsed = true
            peekHeight = resources.displayMetrics.heightPixels
        }
    }

    private fun rows(): List<Row> = listOf(
        Row(R.drawable.ic_subtitles, R.string.mo_subtitles, { subtitlesSummary() }) {
            UiUtil.showSubtitleLanguagesDialog(
                requireActivity(),
                item.availableSubtitles,
                item.videoPreferences.subsLanguages
            ) { value ->
                item.videoPreferences.subsLanguages = value
                refresh()
            }
        },
        Row(R.drawable.ic_money, R.string.mo_sponsorblock, { if (item.useSponsorBlock) getString(R.string.mo_on) else getString(R.string.mo_off) }) {
            // the app-wide preference is the default; this is the one download's own choice
            item.useSponsorBlock = !item.useSponsorBlock
            refresh()
        },
        Row(R.drawable.ic_cut, R.string.mo_cut, { cutSummary() }) {
            CutVideoBottomSheetDialog(item, null, null, object : VideoCutListener {
                override fun onChangeCut(list: List<String>) {
                    item.downloadSections = list.joinToString(",")
                    refresh()
                }

                override fun onMergeCuts(merge: Boolean) {
                    item.mergeCuts = merge
                    refresh()
                }
            }).show(parentFragmentManager, "cutSheet")
        },
        Row(R.drawable.ic_edit, R.string.mo_filename, { filenameSummary() }) {
            UiUtil.showFilenameTemplateDialog(
                requireActivity(),
                item.customFileNameTemplate,
                getString(R.string.mo_filename),
                null,
                item
            ) { template ->
                item.customFileNameTemplate = template
                refresh()
            }
        },
        Row(R.drawable.ic_access_folder, R.string.mo_folder, { folderSummary() }) {
            // the same thing the configure sheet asks for, in the same shape: the folder as a path
            val field = android.widget.EditText(requireContext()).apply {
                setText(FileUtil.getDestination(requireContext(), item.type.name))
                setSingleLine()
                setPadding(48, 32, 48, 32)
            }
            com.google.android.material.dialog.MaterialAlertDialogBuilder(requireContext())
                .setTitle(R.string.mo_folder)
                .setView(field)
                .setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.ok) { _, _ ->
                    // the destination is what the row shows and what the app publishes to, so the
                    // row edits that, not the item's staging path
                    FileUtil.setDestination(requireContext(), item.type.name, field.text.toString().trim())
                    refresh()
                }
                .show()
        },
        Row(R.drawable.ic_terminal, R.string.mo_commands, { commandsSummary() }) {
            AddExtraCommandsDialog(item, object : ExtraCommandsListener {
                override fun onChangeExtraCommand(c: String) {
                    item.extraCommands = c
                    refresh()
                }
            }).show(parentFragmentManager, "extraCommands")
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
            rowsContainer.addView(rowView)
            inflated += row to rowView
        }
    }

    private fun refresh() {
        inflated.forEach { (row, view) ->
            view.findViewById<TextView>(R.id.mo_row_summary).text = row.summary()
        }
        listener.onItemChanged(item)
    }

    private fun subtitlesSummary(): String {
        val preferences = item.videoPreferences
        if (!preferences.embedSubs && !preferences.writeSubs && !preferences.writeAutoSubs && !preferences.burnSubs) {
            return getString(R.string.mo_off)
        }
        // never the raw regular expression on screen: ".*-orig" means every original language
        return when (preferences.subsLanguages) {
            "", ".*-orig" -> getString(R.string.mo_subtitles_all)
            else -> preferences.subsLanguages
        }
    }

    private fun cutSummary(): String = item.downloadSections.ifBlank { getString(R.string.mo_no_cut) }

    private fun filenameSummary(): String {
        val template = item.customFileNameTemplate
        val preferences = androidx.preference.PreferenceManager.getDefaultSharedPreferences(requireContext())
        val default = preferences.getString("filename_template", DEFAULT_TEMPLATE).orEmpty()
        return if (template.isBlank() || template == default) {
            getString(R.string.mo_default_template)
        } else {
            template
        }
    }

    private fun folderSummary(): String {
        // the item's own path is the staging directory while a download runs; what this screen is
        // for is where the file ends up, which is the destination the app publishes to
        val destination = FileUtil.getDestination(requireContext(), item.type.name)
        // the render writes the destination as a breadcrumb: "Downloads / AK Grab"
        return destination.split("/").filter { it.isNotBlank() }.joinToString(" / ")
            .ifBlank { getString(R.string.mo_none) }
    }

    private fun commandsSummary(): String = item.extraCommands.ifBlank { getString(R.string.mo_none) }
}
