package com.ak.grab.ui.downloadcard

import android.annotation.SuppressLint
import android.app.Dialog
import android.os.Bundle
import android.util.DisplayMetrics
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.isVisible
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.preference.PreferenceManager
import com.ak.grab.R
import com.ak.grab.database.enums.MetadataTag
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.database.viewmodel.YTDLPViewModel
import com.google.android.material.bottomsheet.BottomSheetBehavior
import com.google.android.material.bottomsheet.BottomSheetDialogFragment
import com.google.android.material.elevation.SurfaceColors
import com.google.android.material.textfield.TextInputLayout
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The tags that get written into the downloaded file: album, track, year, genre and the rest,
 * depending on whether the download is audio or video.
 *
 * A field the person empties clears the tag from the file, whether the value it held came from the
 * site, from Fill from the link, or from the tags this item already carried. A field that was empty
 * the whole time is left to the site, so opening this sheet and pressing Save changes nothing on
 * its own.
 */
class MetadataBottomSheetDialog(
    private val item: DownloadItem,
    private val onChanged: (() -> Unit)? = null
) : BottomSheetDialogFragment() {

    private lateinit var ytdlpViewModel: YTDLPViewModel
    private lateinit var fieldsContainer: LinearLayout
    private lateinit var autofillButton: Button
    private val inputs = mutableMapOf<MetadataTag, TextInputLayout>()
    private var initialValues: Map<String, String> = emptyMap()

    /** Tags Fill from the link wrote into a field, so emptying that field clears it too */
    private val filledFromLink = mutableSetOf<String>()

    override fun onCreate(savedInstanceState: Bundle?) {
        ytdlpViewModel = ViewModelProvider(requireActivity())[YTDLPViewModel::class.java]
        super.onCreate(savedInstanceState)
    }

    @SuppressLint("RestrictedApi")
    override fun setupDialog(dialog: Dialog, style: Int) {
        super.setupDialog(dialog, style)
        val view = LayoutInflater.from(context).inflate(R.layout.metadata_sheet, null)
        dialog.setContentView(view)
        dialog.window?.navigationBarColor = SurfaceColors.SURFACE_1.getColor(requireActivity())
        // the last fields have to stay reachable above the keyboard
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)

        val tags = MetadataTag.tagsOf(item)
        if (tags == null) {
            dismiss()
            return
        }
        initialValues = HashMap(tags)

        dialog.setOnShowListener {
            val displayMetrics = DisplayMetrics()
            requireActivity().windowManager.defaultDisplay.getMetrics(displayMetrics)
            BottomSheetBehavior.from(view.parent as View).peekHeight = displayMetrics.heightPixels
        }

        fieldsContainer = view.findViewById(R.id.metadata_fields)
        autofillButton = view.findViewById(R.id.metadata_autofill)

        val embedMetadata = PreferenceManager.getDefaultSharedPreferences(requireContext())
            .getBoolean("embed_metadata", true)
        view.findViewById<TextView>(R.id.metadata_note).isVisible = !embedMetadata

        MetadataTag.forType(item.type).forEach { tag -> addField(tag, tags[tag.key].orEmpty()) }

        autofillButton.setOnClickListener { autofill() }
        view.findViewById<Button>(R.id.metadata_done).setOnClickListener { save() }
    }

    private fun addField(tag: MetadataTag, value: String) {
        val layout = LayoutInflater.from(requireContext())
            .inflate(R.layout.metadata_field_item, fieldsContainer, false) as TextInputLayout
        layout.hint = getString(tag.label)
        layout.editText?.inputType = tag.inputType
        layout.editText?.setText(value)
        // the automated run finds a field by what it holds, not by where it happens to sit on a
        // screen that is shorter than the sheet: this tag is the field's key
        layout.editText?.tag = tag.key
        fieldsContainer.addView(layout)
        inputs[tag] = layout
    }

    /**
     * Fills the empty fields from the link itself. A field the person already typed in is never
     * overwritten: what they wrote wins over what the site says.
     */
    private fun autofill() {
        autofillButton.isEnabled = false
        lifecycleScope.launch {
            val values = try {
                withContext(Dispatchers.IO) { ytdlpViewModel.getMetadata(item) }
            } catch (e: Exception) {
                emptyMap()
            }
            values.forEach { (key, value) ->
                val tag = MetadataTag.forType(item.type).firstOrNull { it.key == key } ?: return@forEach
                val field = inputs[tag] ?: return@forEach
                if (field.editText?.text.isNullOrBlank()) {
                    field.editText?.setText(value)
                    filledFromLink.add(tag.key)
                }
            }
            autofillButton.isEnabled = true
        }
    }

    private fun save() {
        val target = MetadataTag.tagsOf(item) ?: return
        val fields = MetadataTag.forType(item.type).associate { tag ->
            tag.key to inputs[tag]?.editText?.text?.toString()?.trim().orEmpty()
        }
        // an empty field is a clear only when it held something while this sheet was open
        val edits = MetadataTag.editsFromSheet(initialValues, filledFromLink, fields)
        if (MetadataTag.applyEdits(listOf(target), initialValues, edits)) onChanged?.invoke()
        dismiss()
    }
}
