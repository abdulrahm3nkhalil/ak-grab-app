package com.ak.grab.util

import android.content.Context
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import com.ak.grab.R
import com.google.android.material.dialog.MaterialAlertDialogBuilder

/**
 * The one place a download folder is chosen. A folder is a MediaStore relative path such as
 * "Movies/AK Grab", so it works on every Android version with no permission and no system
 * picker, and the file ends up in the gallery and the Files app where people look for it.
 */
object DestinationDialog {

    fun show(context: Context, type: String, onSaved: () -> Unit = {}) {
        val density = context.resources.displayMetrics.density
        val padding = (20 * density).toInt()

        val input = EditText(context).apply {
            setText(FileUtil.getDestination(context, type))
            setSingleLine(true)
            hint = context.getString(R.string.destination_hint)
        }
        val container = FrameLayout(context).apply {
            setPadding(padding, (8 * density).toInt(), padding, 0)
            addView(input, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        }

        MaterialAlertDialogBuilder(context)
            .setTitle(R.string.destination_title)
            .setMessage(R.string.destination_message)
            .setView(container)
            .setPositiveButton(R.string.ok) { _, _ ->
                FileUtil.setDestination(context, type, input.text.toString())
                onSaved()
            }
            .setNegativeButton(R.string.cancel, null)
            .show()
    }
}
