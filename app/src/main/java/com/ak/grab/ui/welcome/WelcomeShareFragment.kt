package com.ak.grab.ui.welcome

import android.content.Intent
import android.os.Bundle
import android.view.View
import androidx.fragment.app.Fragment
import com.ak.grab.R

/**
 * The share page, from welcome_share.png: AK Grab lives in the system share sheet, so the page shows
 * that sheet with AK Grab picked out and lets the reader open the real one.
 */
class WelcomeShareFragment : Fragment(R.layout.fragment_welcome_share) {

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        val activity = requireActivity() as WelcomeActivity
        view.findViewById<AkDots>(R.id.welcome_dots)
            .setPages(WelcomeActivity.PAGES, activity.page)

        view.findViewById<View>(R.id.welcome_try_it).setOnClickListener {
            // the real sheet, not a picture of one: this is the gesture the page is teaching
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, SAMPLE_LINK)
            }
            runCatching { startActivity(Intent.createChooser(send, getString(R.string.welcome_share_chooser))) }
        }
        view.findViewById<View>(R.id.welcome_next).setOnClickListener { activity.next() }
    }

    private companion object {
        const val SAMPLE_LINK = "https://www.youtube.com/watch?v=aqz-KE-bpKQ"
    }
}
