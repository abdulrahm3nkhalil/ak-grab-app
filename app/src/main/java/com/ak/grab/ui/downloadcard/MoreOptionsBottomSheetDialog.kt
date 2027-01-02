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
import com.ak.grab.database.enums.MetadataTag
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.util.AkMotion
import com.ak.grab.util.FileNameTemplate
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
        const val DEFAULT_TEMPLATE = FileNameTemplate.DEFAULT
    }

    private class Row(
        @DrawableRes val icon: Int,
        @StringRes val title: Int,
        val summary: () -> String,
        /**
         * Whether this one download carries its own value here, rather than following the app.
         * The render draws exactly one chevron in the accent colour - Cut and crop, the row with a
         * section set on it - and every other chevron dim, so that is the rule: the accent marks a
         * row this download has changed. Folder is app-wide and stays dim even though it always
         * shows a path.
         */
        val overridden: () -> Boolean,
        val onClick: () -> Unit
    )

    private lateinit var rowsContainer: LinearLayout
    private lateinit var inflated: MutableList<Pair<Row, View>>

    /**
     * Rows touched in this sheet. Subtitles and SponsorBlock start out holding the app's own values,
     * so "the item has a value" cannot tell a change from an inheritance - and on the first frame of
     * 528e333 both of them were accent while nobody had touched anything. A row goes accent when the
     * person changes it here, or when the item already carries a value of its own (a section, a
     * file-name template, extra commands).
     */
    private val changed = mutableSetOf<Int>()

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
        Row(R.drawable.ic_subtitles, R.string.mo_subtitles, { subtitlesSummary() }, { false }) {
            UiUtil.showSubtitleLanguagesDialog(
                requireActivity(),
                item.availableSubtitles,
                item.videoPreferences.subsLanguages
            ) { value ->
                item.videoPreferences.subsLanguages = value
                refresh()
            }
        },
        Row(R.drawable.ic_money, R.string.mo_sponsorblock, { if (item.useSponsorBlock) getString(R.string.mo_on) else getString(R.string.mo_off) }, { false }) {
            // the app-wide preference is the default; this is the one download's own choice
            item.useSponsorBlock = !item.useSponsorBlock
            refresh()
        },
        // The switch above says whether this download skips; this row is what it skips, and what
        // each of those would cut. The list itself used to live inside the old card's chip, which
        // this card keeps off its face, so the switch had no way to say what it was switching.
        Row(R.drawable.ic_money, R.string.mo_sponsorblock_categories, { sponsorBlockCategoriesSummary() }, { sponsorBlockCategoriesSet() }) {
            UiUtil.showSponsorBlockCategories(
                requireContext(),
                item.url,
                item.videoPreferences.sponsorBlockFilters
            ) { chosen ->
                item.videoPreferences.sponsorBlockFilters = ArrayList(chosen)
                refresh()
            }
        },
        // Lyrics has a sheet of its own, and until now the only way in was the audio card's own chip,
        // which the compact card does not draw - run 53314595020 tapped the audio side open and the
        // screen still offered Subtitles, SponsorBlock, Cut, Filename and Folder and nothing else. A
        // feature nobody can reach is a bug with a deadline, so the way in is here.
        Row(R.drawable.ic_lyrics, R.string.lyrics, { lyricsSummary() }, { lyricsSet() }) {
            LyricsBottomSheetDialog(item, "", { refresh() })
                .show(parentFragmentManager, "lyricsSheet")
        },
        // Tags sits with Subtitles and SponsorBlock because it is the same kind of thing: a value
        // this one download carries into the file. Until now the only way in was a chip on the old
        // card's adjust panel, and the card this app shows keeps those views off the face - so the
        // sheet had no way in at all.
        Row(R.drawable.ic_edit, R.string.mo_tags, { tagsSummary() }, { tagsSet() }) {
            MetadataBottomSheetDialog(item) { refresh() }
                .show(parentFragmentManager, "metadataSheet")
        },
        Row(R.drawable.ic_cut, R.string.mo_cut, { cutSummary() }, { item.downloadSections.isNotBlank() }) {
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
        Row(R.drawable.ic_edit, R.string.mo_filename, { filenameSummary() }, { filenameSet() }) {
            // the render gives this row a screen of its own: the name, the author and the container
            // it is built from, with what the file will actually be called above them
            FileNameBottomSheetDialog(item, object : FileNameBottomSheetDialog.Listener {
                override fun onItemChanged(item: DownloadItem) {
                    listener.onItemChanged(item)
                    refresh()
                }
            }).show(parentFragmentManager, "fileNameSheet")
        },
        Row(R.drawable.ic_access_folder, R.string.mo_folder, { folderSummary() }, { false }) {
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
        Row(R.drawable.ic_terminal, R.string.mo_commands, { commandsSummary() }, { item.extraCommands.isNotBlank() }) {
            AddExtraCommandsDialog(item, object : ExtraCommandsListener {
                override fun onChangeExtraCommand(c: String) {
                    item.extraCommands = c
                    refresh()
                }
            }).show(parentFragmentManager, "extraCommands")
        }
    ).filter { row ->
        // a command download has no tags to write, and the sheet would open with no fields at all
        row.title != R.string.mo_tags || MetadataTag.forType(item.type).isNotEmpty()
    }

    private fun buildRows() {
        rowsContainer.removeAllViews()
        inflated.clear()
        rows().forEachIndexed { index, row ->
            if (index > 0) {
                rowsContainer.addView(View(requireContext()).apply {
                    // one pixel: the render's divider is a hairline, and a full dp of line colour
                    // between six rows reads as a gap rather than a rule
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        1
                    )
                    setBackgroundColor(requireContext().getColor(R.color.ak_line))
                })
            }
            val rowView = layoutInflater.inflate(R.layout.item_more_option_row, rowsContainer, false)
            rowView.findViewById<ImageView>(R.id.mo_row_icon).setImageResource(row.icon)
            rowView.findViewById<TextView>(R.id.mo_row_title).setText(row.title)
            rowView.findViewById<TextView>(R.id.mo_row_summary).text = row.summary()
            tintChevron(rowView, row, index)
            rowView.setOnClickListener {
                if (row.title != R.string.mo_folder) changed.add(index)
                row.onClick()
            }
            // the chevron moves under the finger; the row does not, so nothing under the tap shifts
            rowView.setOnTouchListener(
                AkMotion.nudgeOnPress(rowView, rowView.findViewById(R.id.mo_row_chevron))
            )
            rowsContainer.addView(rowView)
            inflated += row to rowView
        }
    }

    private fun refresh() {
        inflated.forEachIndexed { index, (row, view) ->
            view.findViewById<TextView>(R.id.mo_row_summary).text = row.summary()
            tintChevron(view, row, index)
        }
        listener.onItemChanged(item)
    }

    /** The accent chevron means "this download changed this row", nothing else. */
    private fun tintChevron(rowView: View, row: Row, index: Int) {
        // the tint list, not a colour filter: the row layout already sets app:tint, and a filter
        // set underneath it does not win
        val accent = index in changed || row.overridden()
        val color = if (accent) R.color.ak_yellow else R.color.ak_dim
        rowView.findViewById<ImageView>(R.id.mo_row_chevron).imageTintList =
            android.content.res.ColorStateList.valueOf(requireContext().getColor(color))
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

    /** What this download does with lyrics, by the two switches the sheet carries. */
    private fun lyricsSummary(): String {
        val prefs = item.audioPreferences
        return when {
            prefs.embedLyrics && prefs.saveLrc -> getString(R.string.embed_lyrics) + " + .lrc"
            prefs.embedLyrics -> getString(R.string.embed_lyrics)
            prefs.saveLrc -> ".lrc"
            else -> getString(R.string.mo_off)
        }
    }

    private fun lyricsSet(): Boolean {
        val prefs = item.audioPreferences
        return prefs.embedLyrics || prefs.saveLrc
    }

    /** How many categories this download would cut, or that it follows the app. */
    private fun sponsorBlockCategoriesSummary(): String {
        if (!item.useSponsorBlock) return getString(R.string.mo_off)
        val chosen = item.videoPreferences.sponsorBlockFilters.filter { it.isNotBlank() }
        if (chosen.isEmpty()) return getString(R.string.mo_sponsorblock_categories_app)
        return getString(R.string.mo_sponsorblock_categories_count, chosen.size)
    }

    private fun sponsorBlockCategoriesSet(): Boolean =
        item.useSponsorBlock && item.videoPreferences.sponsorBlockFilters.any { it.isNotBlank() }

    private fun cutSummary(): String = item.downloadSections.ifBlank { getString(R.string.mo_no_cut) }

    /** The tags this download will carry, by the same names the sheet uses for them. */
    private fun tagsSummary(): String {
        val set = MetadataTag.tagsOf(item).orEmpty().filterValues { it.isNotBlank() }
        if (set.isEmpty()) return getString(R.string.mo_tags_none)
        return MetadataTag.entries
            .filter { set.containsKey(it.key) }
            .joinToString(", ") { getString(it.label) }
    }

    private fun tagsSet(): Boolean =
        MetadataTag.tagsOf(item).orEmpty().any { (_, value) -> value.isNotBlank() }

    /** A file name template this download carries, as opposed to the app's own default. */
    private fun filenameSet(): Boolean {
        val template = item.customFileNameTemplate
        if (template.isBlank()) return false
        val preferences = androidx.preference.PreferenceManager.getDefaultSharedPreferences(requireContext())
        val default = preferences.getString("filename_template", DEFAULT_TEMPLATE).orEmpty()
        return template != default
    }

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
        return FileUtil.destinationBreadcrumb(requireContext(), item.type.name)
            .ifBlank { getString(R.string.mo_none) }
    }

    private fun commandsSummary(): String = item.extraCommands.ifBlank { getString(R.string.mo_none) }
}
