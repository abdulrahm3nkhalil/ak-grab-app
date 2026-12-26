package com.ak.grab.ui.welcome

import android.content.Intent
import android.content.SharedPreferences
import android.os.Bundle
import androidx.activity.addCallback
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.IntentCompat
import androidx.core.content.edit
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentTransaction
import androidx.lifecycle.ViewModelProvider
import androidx.preference.PreferenceManager
import com.ak.grab.MainActivity
import com.ak.grab.R
import com.ak.grab.database.viewmodel.WelcomeViewModel
import com.ak.grab.util.ThemeUtil
import com.ak.grab.work.background.UpdateCheckWorker
import com.google.android.material.elevation.SurfaceColors

/**
 * First-run flow: intro (with backup restore), share, permissions and update preferences.
 * [MainActivity] hands over to it until [PREF_COMPLETED] is set.
 *
 * The pages come from the welcome renders, which carry their own buttons and dots, so this class is
 * the container and the navigation and nothing else.
 */
class WelcomeActivity : AppCompatActivity() {
    private lateinit var viewModel: WelcomeViewModel

    private val preferences: SharedPreferences by lazy { PreferenceManager.getDefaultSharedPreferences(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        // The switch arrives on the intent MainActivity forwards, not on this activity's own: on a
        // first launch MainActivity hands the launch intent over and finishes, so reading only
        // this one left the typed mark unmeasured while the underline reported fine.
        com.ak.grab.util.AkTrace.enabled = intent?.getBooleanExtra("ak.trace", false) == true ||
            androidx.core.content.IntentCompat.getParcelableExtra(intent, EXTRA_NEXT_INTENT, Intent::class.java)
                ?.getBooleanExtra("ak.trace", false) == true
        com.ak.grab.util.AkNetwork.forcedMetered = intent?.getBooleanExtra("ak.metered", false) == true
        if (intent?.hasExtra("ak.promote") == true) {
            com.ak.grab.util.AkPromote.force(intent.getBooleanExtra("ak.promote", true))
        }
        ThemeUtil.updateTheme(this)
        window.navigationBarColor = SurfaceColors.SURFACE_2.getColor(this)
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_welcome)

        // The welcome screen came out in Material's baseline colours - a lavender Get started button
        // on a #1C1C1E background - while Theme.AK defines all of those roles. This says which
        // theme the activity actually resolved and what colourPrimary and colorSurface are, so the
        // cause is read rather than guessed.
        runCatching {
            val tv = android.util.TypedValue()
            val hasTheme = theme.resolveAttribute(com.google.android.material.R.attr.colorPrimary, tv, true)
            val surface = android.util.TypedValue()
            val hasSurface = theme.resolveAttribute(com.google.android.material.R.attr.colorSurface, surface, true)
            android.util.Log.d(
                "AKTHEME",
                "welcome theme=${theme} colorPrimaryResolved=$hasTheme 0x${Integer.toHexString(tv.data)} " +
                    "colorSurfaceResolved=$hasSurface 0x${Integer.toHexString(surface.data)} " +
                    "windowBackground=${window.decorView.background}"
            )
        }
        viewModel = ViewModelProvider(this)[WelcomeViewModel::class.java]

        onBackPressedDispatcher.addCallback(this) {
            if (viewModel.page > 0) {
                goTo(viewModel.page - 1)
            } else {
                isEnabled = false
                onBackPressedDispatcher.onBackPressed()
            }
        }

        if (savedInstanceState == null) {
            supportFragmentManager.beginTransaction()
                .replace(R.id.welcome_container, createPage(viewModel.page))
                .commit()
        }
    }

    private fun createPage(page: Int): Fragment = when (page) {
        // the design's order, and its three pages: intro, permissions, share. Both welcome renders
        // draw three dots with the permissions page holding the middle one, and the approved screen
        // list is those three; the updates page that used to be fourth is gone, and its switches
        // still live in Settings.
        0 -> WelcomeIntroFragment()
        1 -> WelcomePermissionsFragment()
        else -> WelcomeShareFragment()
    }

    /** The page's own button: the last page saves and opens the app, every other page moves on. */
    fun next() {
        if (viewModel.page >= LAST_PAGE) finishWelcome() else goTo(viewModel.page + 1)
    }

    fun goTo(page: Int) {
        if (page !in 0..LAST_PAGE) return
        viewModel.page = page
        supportFragmentManager.beginTransaction()
            .setTransition(FragmentTransaction.TRANSIT_FRAGMENT_FADE)
            .replace(R.id.welcome_container, createPage(page))
            .commit()
    }

    /** Kept for the permissions page, whose rows can block the way on. */
    fun setNextEnabled(enabled: Boolean) {
    }

    /** The page on screen, for a page's own dots. */
    val page: Int get() = viewModel.page

    /** Saves the choices from the last page, marks the flow as done and opens the app. */
    private fun finishWelcome() {
        val channels = resources.getStringArray(R.array.ytdlp_source)
        val channelValues = resources.getStringArray(R.array.ytdlp_source_values)
        val builtIn = channelValues.indexOf(viewModel.ytdlpSource)
        val label = if (builtIn >= 0) channels[builtIn] else viewModel.ytdlpSourceLabel

        preferences.edit(commit = true) {
            putBoolean("update_app", viewModel.updateApp)
            putBoolean("auto_update_ytdlp", viewModel.autoUpdateYtdlp)
            putString("ytdlp_source", viewModel.ytdlpSource)
            putString("ytdlp_source_label", label)
            putBoolean("asked_auto_update_preferences", true)
            putBoolean(PREF_COMPLETED, true)
        }

        scheduleUpdateCheckWorker()
        launchMain()
    }


    fun onBackupRestored(settingsRestored: Boolean) {
        viewModel.restoredSettings = settingsRestored
        if (settingsRestored) {
            viewModel.updateApp = preferences.getBoolean("update_app", viewModel.updateApp)
            viewModel.autoUpdateYtdlp = preferences.getBoolean("auto_update_ytdlp", viewModel.autoUpdateYtdlp)
            viewModel.ytdlpSource = preferences.getString("ytdlp_source", viewModel.ytdlpSource) ?: viewModel.ytdlpSource
            viewModel.ytdlpSourceLabel = preferences.getString("ytdlp_source_label", viewModel.ytdlpSourceLabel) ?: viewModel.ytdlpSourceLabel
        }
        goTo(1)
    }

    fun scheduleUpdateCheckWorker() {
        val checkUpdatesApp = preferences.getBoolean("update_app", true)
        val checkUpdatesYTDL = preferences.getBoolean("auto_update_ytdlp", true)

        if (checkUpdatesApp || checkUpdatesYTDL) {
            UpdateCheckWorker.schedule(applicationContext)
        }
    }

    private fun launchMain() {
        // resume whatever launched the app (a shortcut, a link) instead of dropping it
        val next = IntentCompat.getParcelableExtra(intent, EXTRA_NEXT_INTENT, Intent::class.java)
            ?: Intent(this, MainActivity::class.java)
        startActivity(Intent(next).putExtra(EXTRA_FROM_WELCOME, true))
        finish()
    }

    companion object {
        const val PREF_COMPLETED = "welcome_completed"
        const val EXTRA_NEXT_INTENT = "welcome_next_intent"
        const val EXTRA_FROM_WELCOME = "from_welcome"
        const val PAGES = 3
        private const val LAST_PAGE = PAGES - 1

        /** Users who already answered the old update dialog have been through setup, so they skip this. */
        fun isNeeded(preferences: SharedPreferences): Boolean =
            !preferences.getBoolean(PREF_COMPLETED, false) &&
                    !preferences.getBoolean("asked_auto_update_preferences", false)
    }
}
