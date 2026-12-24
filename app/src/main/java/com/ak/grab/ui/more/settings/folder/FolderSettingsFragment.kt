package com.ak.grab.ui.more.settings.folder

import android.app.Activity
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.navigation.fragment.findNavController
import androidx.preference.Preference
import androidx.preference.PreferenceManager
import androidx.preference.SwitchPreferenceCompat
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import com.ak.grab.R
import com.ak.grab.database.viewmodel.DownloadViewModel
import com.ak.grab.ui.more.settings.BaseSettingsFragment
import com.ak.grab.ui.more.settings.SettingsRegistry
import com.ak.grab.util.FileUtil
import com.ak.grab.util.UiUtil
import com.ak.grab.work.MoveCacheFilesWorker
import com.google.android.material.snackbar.Snackbar
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

class FolderSettingsFragment : BaseSettingsFragment() {
    override val title: Int = R.string.directories
    private lateinit var editor: SharedPreferences.Editor

    override fun onCreatePreferences(savedInstanceState: Bundle?, rootKey: String?) {
        val preferenceXMLRes = R.xml.folders_preference
        setPreferencesFromResource(preferenceXMLRes, rootKey)
        SettingsRegistry.bindFragment(this, preferenceXMLRes)

        val preferences = PreferenceManager.getDefaultSharedPreferences(requireContext())
        editor = preferences.edit()

        findPreference<Preference>("reset_preferences")?.setOnPreferenceClickListener {
            UiUtil.showGenericConfirmDialog(requireContext(), getString(R.string.reset), getString(R.string.reset_preferences_in_screen)) {
                resetPreferences(editor, preferenceXMLRes)
                requireActivity().recreate()
                findNavController().currentDestination?.id?.apply {
                    findNavController().popBackStack(this,true)
                    findNavController().navigate(this)
                }
            }
            true
        }

    }

    override fun onResume() {
        super.onResume()

        // the app writes only to its own storage and publishes through MediaStore, so the cache
        // folder is always reachable through the system picker and nothing here needs gating
        findPreference<Preference>("cache_path")?.isEnabled = true

        // sizes may have changed in the temporary files screen
        findPreference<Preference>("temporary_files")?.let { FolderSettingsModule.bindLogic(it, this) }

        refreshUI()
    }
}