package com.ak.grab

import android.util.Log
import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.webkit.WebView
import android.widget.Toast
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.preference.PreferenceManager
import com.ak.grab.core.RuntimeManager
import com.ak.grab.core.models.ExecuteException
import com.ak.grab.database.DBManager
import com.ak.grab.database.repository.ObserveSourcesRepository
import com.ak.grab.services.BgUtilsPoTokenGeneratorService
import com.ak.grab.util.AkCleanup
import com.ak.grab.util.ApkInstallUtil
import com.ak.grab.util.BgUtilsPoTokenGeneratorUtil
import com.ak.grab.util.Extensions.hasReachedEnd
import com.ak.grab.util.FileNameTemplate
import com.ak.grab.util.FileUtil
import com.ak.grab.util.NotificationUtil
import com.ak.grab.util.ObserveAlarmScheduler
import com.ak.grab.util.ThemeUtil
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch


class App : Application() {

    override fun onCreate() {
        super.onCreate()
        instance = this
        // The mobile data warning needs an activity to appear on, and the queue is started from
        // places that only hold an application context. This is the one place that sees every
        // activity come and go, so the reference is kept here and handed over weakly.
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            override fun onActivityResumed(activity: Activity) = com.ak.grab.util.AkNetwork.attach(activity)
            override fun onActivityPaused(activity: Activity) = com.ak.grab.util.AkNetwork.detach(activity)
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
            override fun onActivityStarted(activity: Activity) = Unit
            override fun onActivityStopped(activity: Activity) = Unit
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
            override fun onActivityDestroyed(activity: Activity) = Unit
        })

        val sharedPreferences =  PreferenceManager.getDefaultSharedPreferences(this@App)
        setDefaultValues()
        // after the xml defaults are written, so the stored copy of the old default is replaced
        FileNameTemplate.migrateStoredDefaults(sharedPreferences)
        migrateDownloadFolders()
        ThemeUtil.init(this)

        val processName = getProcessNameImpl()
        if (processName.endsWith(":incognito_process") && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            WebView.setDataDirectorySuffix("incognito_store")
            return
        }

        applicationScope = CoroutineScope(SupervisorJob())
        applicationScope.launch((Dispatchers.IO)) {
            try {
                createNotificationChannels()
                // before anything else can be written: a stale staged file from a failed publish is
                // storage the person cannot see, and a day-old one cannot belong to a live download
                AkCleanup.sweep(this@App)
                // load the four sounds now, so the first press of a session is not the one that
                // arrives before the pool is ready
                com.ak.grab.util.AkSound.warm(this@App)
                initLibraries()
                // The engine version is logged from MainActivity now, not here: a share opens a
                // panel, not the app, and it should not start the engine to answer a question
                // nobody asked at that moment.

                val appVer = sharedPreferences.getString("version", "")!!
                if(appVer.isEmpty() || appVer != BuildConfig.VERSION_NAME){
                    sharedPreferences.edit(commit = true){
                        putString("version", BuildConfig.VERSION_NAME)
                    }
                }

                val db = DBManager.getInstance(this@App)
                // a download still marked as running when the app starts again means the process
                // was killed mid-download, which is the moment to offer the battery exemption
                runCatching {
                    if (db.downloadDao.getDownloadsCountByStatus(listOf("Processing")) > 0) {
                        sharedPreferences.edit()
                            .putBoolean(com.ak.grab.util.PermissionPrompts.pendingBattery(), true)
                            .apply()
                    }
                }
                // A download card is posted ongoing, so it cannot be swiped away, and the only things
                // that cancel it are the worker, the pause/cancel receivers and a resume that finishes
                // the download. Kill the app mid-download and the card stays in the shade until the
                // app is opened and that download is resumed and finished. Nothing swept it at launch.
                // The notification id is the row id, so every row that is not Active now has a card
                // that should not exist.
                // The gap that is left: a row that was deleted outright has no id to look up, and its
                // card stays. Closing that needs the posted ids recorded somewhere that survives the
                // process, which is a bigger change than this one.
                runCatching {
                    val notificationUtil = NotificationUtil(this@App)
                    val stale = db.downloadDao.getDownloadIdsNotActive()
                    stale.forEach { notificationUtil.cancelDownloadNotification(it.toInt()) }
                    if (stale.isNotEmpty()) {
                        Log.i("AKCLEAN", "notifications cancelled=$stale.size for rows that are not running")
                    }
                }
                val scheduler = ObserveAlarmScheduler(this@App)
                db.observeSourcesDao.getAllSources()
                    .filter { it.status == ObserveSourcesRepository.SourceStatus.ACTIVE && !it.hasReachedEnd() }
                    .forEach { scheduler.schedule(it) }         // idempotent: FLAG_UPDATE_CURRENT updates in place

            }catch (e: Exception){
                Looper.prepare().runCatching {
                    Toast.makeText(this@App, e.message, Toast.LENGTH_SHORT).show()
                }
                e.printStackTrace()
            }
        }
    }
    fun logEngineVersion() {
        applicationScope.launch(Dispatchers.IO) {
            // The yt-dlp zipapp is unpacked on first run, and a probe that reads it while it is
            // still being written fails with "zipimport: bad local file header". That is a race
            // in the probe, not a broken engine, so it gets a second attempt before it reports.
            var lastError: Throwable? = null
            for (attempt in 1..2) {
                val result = runCatching {
                    val request = com.ak.grab.core.models.YTDLRequest(emptyList())
                    request.addOption("--version")
                    val response = RuntimeManager.getInstance().execute(request)
                    response.out.lineSequence()
                        .map { it.trim() }
                        .firstOrNull { it.isNotBlank() } ?: "unknown"
                }
                result.onSuccess { version ->
                    android.util.Log.i("AKGrabEngine", "AKGRAB_ENGINE_VERSION=$version attempt=$attempt")
                    return@launch
                }
                lastError = result.exceptionOrNull()
                if (attempt == 1) kotlinx.coroutines.delay(15000)
            }
            android.util.Log.e("AKGrabEngine", "AKGRAB_ENGINE_ERROR=${lastError?.message}")
        }
    }

    @Throws(ExecuteException::class)
    private fun initLibraries() {
        RuntimeManager.getInstance().init(this)
    }

    private fun setDefaultValues(){
        val SPL = 1
        val sp = PreferenceManager.getDefaultSharedPreferences(this)
        if (sp.getInt("spl", 0) != SPL) {
            PreferenceManager.setDefaultValues(this, R.xml.root_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.downloading_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.general_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.processing_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.folders_preference, true)
            PreferenceManager.setDefaultValues(this, R.xml.updating_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.ytdlp_update_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.app_update_preferences, true)
            PreferenceManager.setDefaultValues(this, R.xml.advanced_preferences, true)
            sp.edit().putInt("spl", SPL).apply()
        }

    }

    /**
     * Downloads used to default to /Download/YTDLnis, a raw path outside the app's own storage.
     * On Android 11+ that path is only writable with all-files access, which this app no longer
     * asks for. A folder restored from an old backup would silently fail, so any stored raw path
     * that cannot be written is replaced by the new default and the user is told on first launch.
     * A folder the user picked through the system picker is a content:// URI and is left alone.
     */
    private fun migrateDownloadFolders() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val sp = PreferenceManager.getDefaultSharedPreferences(this)
        if (sp.getBoolean("download_folders_checked", false)) return

        // an old folder becomes the MediaStore relative folder with the same name, so a restored
        // backup keeps saving where it used to instead of failing silently
        val pairs = listOf(
            Triple("music_path", FileUtil.DEFAULT_AUDIO_DESTINATION, "audio"),
            Triple("video_path", FileUtil.DEFAULT_VIDEO_DESTINATION, "video"),
            Triple("command_path", FileUtil.DEFAULT_OTHER_DESTINATION, "other")
        )
        var changed = false
        val editor = sp.edit()
        pairs.forEach { (key, fallback, type) ->
            val stored = sp.getString(key, "").orEmpty()
            // a folder chosen with the system picker is a content:// URI, and it is a real choice the
            // person made. sanitizeDestination can only produce a MediaStore relative path, so
            // running this one over it replaced his folder with Movies/AK Grab at first launch and
            // the notice then said downloads had moved - without saying his choice was dropped.
            // moveFile and moveToProvider already handle a content:// destination.
            if (stored.startsWith("content://")) return@forEach
            val mapped = FileUtil.sanitizeDestination(stored, fallback)
            if (stored != mapped) {
                editor.putString(key, mapped)
                // only a folder the user actually had counts as moved: an empty preference is
                // just a fresh install, and telling a new user their downloads moved is a lie
                if (stored.isNotBlank()) changed = true
            }
            // keep the display helpers honest about what is stored
            if (mapped != FileUtil.getDestination(this, type)) changed = true
        }
        editor.putBoolean("download_folders_checked", true)
        if (changed) editor.putBoolean("download_folder_moved", true)
        editor.commit()
    }

    private fun createNotificationChannels() {
        val notificationUtil = NotificationUtil(this)
        notificationUtil.createNotificationChannel()
    }

    private fun getProcessNameImpl() : String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            getProcessName()
        } else {
            packageName
        }
    }

    companion object {
        private const val TAG = "App"
        private lateinit var applicationScope: CoroutineScope

        /**
         * Work that must outlive whatever screen asked for it. AkResume runs here: on a lifecycle
         * scope, rotating the screen between the requeue write and startDownloadWorker cancelled the
         * coroutine and left rows at Queued with no worker - the corpse AkResume exists to remove.
         */
        fun appScope(): CoroutineScope = applicationScope

        lateinit var instance: App
    }
}