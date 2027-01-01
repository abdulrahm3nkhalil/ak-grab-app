package com.ak.grab.util

import android.content.Context
import android.content.Intent
import android.os.Build
import com.ak.grab.BuildConfig
import com.ak.grab.R

/**
 * The feedback message, in one place.
 *
 * It used to live only inside the Settings preference, which put it four taps deep: Settings, then
 * About, then the row. The More screen has its own row now and both open this, so the message
 * cannot drift between them. Nothing leaves the phone until the person picks a destination in the
 * system chooser; no address is invented here.
 */
object AkFeedback {

    fun send(context: Context) {
        val body = buildString {
            appendLine("AK Grab ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            appendLine("Android ${Build.VERSION.RELEASE}, API ${Build.VERSION.SDK_INT}")
            appendLine("${Build.MANUFACTURER} ${Build.MODEL}")
            appendLine()
            appendLine("What happened:")
        }
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, context.getString(R.string.feedback))
            putExtra(Intent.EXTRA_TEXT, body)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        runCatching {
            context.startActivity(Intent.createChooser(send, context.getString(R.string.feedback)))
        }
    }
}
