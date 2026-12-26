package com.ak.grab.util

import android.app.Activity
import android.content.Intent
import android.net.Uri

/**
 * The credit line, "MADE BY عبد الرحمن خليل", and where it goes.
 *
 * Both the home screen and the More screen draw it, so the destination lives here and nowhere else:
 * putting his page in [URL] makes both tappable at once, and there is no second place to forget.
 *
 * [URL] is null until he sends the address. While it is null a tap does nothing - a credit that opens
 * a page we made up would be worse than a credit that waits.
 */
object AkCredit {

    /**
     * His page. One constant, deliberately: this is the only line that changes.
     *
     * This is the link he sent. It and the older share link in @string/dev_url both resolve to the
     * same profile - https://www.facebook.com/Abdulrahm3nkhalil/ - checked by following each one and
     * reading its canonical URL and og:title ("Abdulrahman Khalil") on 26 December 2026. The About
     * row keeps its own string; both point at one page.
     */
    const val URL: String? = "https://www.facebook.com/share/1EM4JFXMtp/"

    fun open(activity: Activity) {
        val url = URL ?: return
        runCatching {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        }
    }
}
