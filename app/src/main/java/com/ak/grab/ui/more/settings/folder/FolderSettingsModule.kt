package com.ak.grab.ui.more.settings.folder

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import androidx.core.content.edit
import androidx.lifecycle.lifecycleScope
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceManager
import androidx.preference.SwitchPreferenceCompat
import com.ak.grab.R
import com.ak.grab.ui.more.settings.SettingHost
import com.ak.grab.ui.more.settings.SettingModule
import com.ak.grab.util.DestinationDialog
import com.ak.grab.util.FileUtil
import com.ak.grab.util.TemporaryFilesUtil
import com.ak.grab.util.UiUtil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.HashSet

object FolderSettingsModule: SettingModule {

    const val MUSIC_PATH_CODE = 33333
    const val VIDEO_PATH_CODE = 55555
    const val COMMAND_PATH_CODE = 77777
    const val CACHE_PATH_CODE = 99999

    override fun bindLogic(
        pref: Preference,
        host: SettingHost
    ) {
        val context = pref.context
        val preferences = PreferenceManager.getDefaultSharedPreferences(context)

        when(pref.key) {
            "music_path", "video_path", "command_path" -> {
                val type = when (pref.key) {
                    "music_path" -> "audio"
                    "video_path" -> "video"
                    else -> "other"
                }
                pref.apply {
                    summary = FileUtil.displayDestination(context, type)
                    onPreferenceClickListener = Preference.OnPreferenceClickListener {
                        DestinationDialog.show(context, type) {
                            summary = FileUtil.displayDestination(context, type)
                        }
                        true
                    }
                }
            }

            "save_subdirectory" -> {
                pref.apply {
                    setOnPreferenceChangeListener { _, newValue ->
                        val list = newValue as HashSet<String>

                        if (list.isEmpty()) {
                            preferences.edit(commit = true) {
                                putBoolean("trim_filenames", false)
                            }
                        }
                        host.findPref("trim_filenames")?.apply {
                            isEnabled = list.isEmpty()
                            if (list.isNotEmpty()){
                                (this as SwitchPreferenceCompat).isChecked = false
                            }
                        }
                        host.refreshUI()
                        true
                    }
                }
            }
            "trim_filenames" -> {
                pref.apply {
                    isEnabled = preferences.getStringSet("save_subdirectory", setOf())!!.isEmpty()
                }
            }
            "no_part" -> {
                (pref as SwitchPreferenceCompat).apply {
                    setOnPreferenceChangeListener { _, newValue ->
                        if(newValue as Boolean){
                            preferences.edit(commit = true) {
                                putBoolean("keep_cache", false)
                            }
                        }
                        (host.findPref("keep_cache") as? SwitchPreferenceCompat)?.apply {
                            if (newValue) {
                                isEnabled = false
                                isChecked = false
                            } else {
                                isEnabled = true
                            }
                        }
                        host.refreshUI()
                        true
                    }
                }
            }
            "keep_cache" -> {
                (pref as SwitchPreferenceCompat).apply {
                    val noFragments = preferences.getBoolean("no_part", false)
                    if (noFragments) {
                        isEnabled = false
                        isChecked = false
                    } else {
                        isEnabled = true
                    }
                }
            }
            "cache_downloads" -> {
                (pref as SwitchPreferenceCompat).apply {
                    if (FileUtil.hasAllFilesAccess()) {
                        isEnabled = true
                    } else {
                        isEnabled = false
                        preferences.edit(commit = true) {
                            putBoolean(pref.key, true)
                        }
                    }
                }
            }
            "file_name_template" -> {
                pref.apply {
                    title = "${context.getString(R.string.file_name_template)} [${context.getString(R.string.video)}]"
                    summary = preferences.getString(pref.key, "%(uploader).30B - %(title).170B")

                    setOnPreferenceClickListener {
                        UiUtil.showFilenameTemplateDialog(host.getHostContext(),pref.summary.toString(), "${context.getString(
                            R.string.file_name_template)} [${context.getString(R.string.video)}]") {
                            preferences.edit(commit = true) {
                                putString(pref.key, it)
                            }
                            summary = it
                            host.refreshUI()
                        }
                        false
                    }
                }
            }
            "file_name_template_audio" -> {
                pref.apply {
                    title = "${context.getString(R.string.file_name_template)} [${context.getString(R.string.audio)}]"
                    summary = preferences.getString(pref.key, "%(uploader).30B - %(title).170B")

                    setOnPreferenceClickListener {
                        UiUtil.showFilenameTemplateDialog(host.getHostContext(), pref.summary.toString(), "${context.getString(
                            R.string.file_name_template)} [${context.getString(R.string.audio)}]") {
                            preferences.edit(commit = true) {
                                putString(pref.key, it)
                            }
                            summary = it
                            host.refreshUI()
                        }
                        false
                    }
                }
            }
            "temporary_files" -> {
                pref.apply {
                    host.hostLifecycleOwner.lifecycleScope.launch {
                        val total = withContext(Dispatchers.IO) {
                            TemporaryFilesUtil.Category.values().sumOf { TemporaryFilesUtil.getSize(context, it) }
                        }
                        summary = TemporaryFilesUtil.formatSize(total)
                        host.refreshUI()
                    }
                    setOnPreferenceClickListener {
                        host.requestNavigate(R.id.temporaryFilesFragment)
                        true
                    }
                }
            }

        }
    }

    private fun changePath(host: SettingHost, p: Preference?, data: Intent?, requestCode: Int) {
        val path = data!!.data.toString()
        p!!.summary = FileUtil.formatPath(data.data.toString())
        val sharedPreferences = PreferenceManager.getDefaultSharedPreferences(host.getHostContext())
        val editor = sharedPreferences.edit()
        when (requestCode) {
            MUSIC_PATH_CODE -> editor.putString("music_path", path)
            VIDEO_PATH_CODE -> editor.putString("video_path", path)
            COMMAND_PATH_CODE -> editor.putString("command_path", path)
            CACHE_PATH_CODE -> editor.putString("cache_path", path)
        }
        editor.apply()
        host.refreshUI()
    }
}