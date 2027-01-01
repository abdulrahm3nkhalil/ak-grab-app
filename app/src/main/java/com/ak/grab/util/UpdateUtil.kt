package com.ak.grab.util

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.util.Log
import androidx.preference.PreferenceManager
import com.ak.grab.BuildConfig
import com.ak.grab.R
import com.ak.grab.core.RuntimeManager
import com.ak.grab.core.models.YTDLRequest
import com.ak.grab.core.packages.PackageBase.Companion.sharedClient
import com.ak.grab.database.models.GithubRelease
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import okhttp3.Request
import java.io.File
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import kotlin.coroutines.cancellation.CancellationException


class UpdateUtil(var context: Context) {
    private val tag = "UpdateUtil"
    private val sharedPreferences = PreferenceManager.getDefaultSharedPreferences(context)

    private val channelMap = mapOf(
        Pair<String, RuntimeManager.UpdateChannel>("stable", RuntimeManager.UpdateChannel.STABLE),
        Pair<String, RuntimeManager.UpdateChannel>("nightly", RuntimeManager.UpdateChannel.NIGHTLY),
        Pair<String, RuntimeManager.UpdateChannel>("master", RuntimeManager.UpdateChannel.MASTER)
    )

    /**
     * A version as a number, for comparing two of them.
     *
     * It used to be `replace(".","").padEnd(10,'0').toInt()`, which is fine for 1.7.1 and throws for
     * anything with a three-digit major: "4.0.0" becomes "4000000000", which does not fit in an Int,
     * so the parse threw NumberFormatException and the whole update check failed with it - before it
     * had compared anything. That is why no release could ever be offered to a 4.x build, and it is
     * why the app on his phone says it cannot check rather than that it is up to date.
     *
     * Three parts, each its own field, as a Long: major * 1e6 + minor * 1e3 + patch. A tag like
     * "v4.0.1" and a version name like "4.0.0" go through the same function, so they stay comparable.
     */
    private fun String.tagNameToVersionNumber() : Long {
        val parts = this.removePrefix("v")
            .substringBefore("-")
            .split(".")
            .mapNotNull { part -> part.takeWhile { it.isDigit() }.toIntOrNull() }
        return (parts.getOrNull(0)?.toLong() ?: 0L) * 1_000_000L +
            (parts.getOrNull(1)?.toLong() ?: 0L) * 1_000L +
            (parts.getOrNull(2)?.toLong() ?: 0L)
    }

    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    fun tryGetNewVersion(force: Boolean = false) : Result<GithubRelease> {
        try {
            // The gate is read before any network call, and the time of the attempt is written
            // before it too: a check that fails or times out still counts as this day's check, or a
            // broken connection turns into a request on every launch and the 60-an-hour limit is
            // gone. A manual check from the settings card passes force = true.
            if (!force) {
                val last = sharedPreferences.getLong(APP_LAST_CHECK_KEY, 0L)
                if (System.currentTimeMillis() - last < APP_CHECK_INTERVAL_MS) {
                    return Result.failure(Error("not due"))
                }
            }
            sharedPreferences.edit().putLong(APP_LAST_CHECK_KEY, System.currentTimeMillis()).apply()

            val skippedVersions = sharedPreferences.getString("skip_updates", "")?.split(",")?.distinct()?.toMutableList() ?: mutableListOf()
            val res = getGithubReleases()

            if (res.isEmpty()){
                return Result.failure(Error(context.getString(R.string.network_error)))
            }

            val currentVersion = BuildConfig.VERSION_NAME
            val currentVerNumber = currentVersion.tagNameToVersionNumber()

            val useBeta = sharedPreferences.getBoolean("update_beta", false)
            var isInLatest = true

            var v: GithubRelease
            if (useBeta) {
                v = res.firstOrNull { it.tag_name.contains("beta", true) } ?: res.first()
                val stableV = res.first { !it.tag_name.contains("beta", true) }

                val incomingVerNumber = v.tag_name.removePrefix("v").tagNameToVersionNumber()
                val incomingStableVerNumber = stableV.tag_name.removePrefix("v").tagNameToVersionNumber()

                //if in beta but latest stable higher
                if (currentVerNumber < incomingStableVerNumber) {
                    isInLatest = false
                    v = stableV
                }else{
                    isInLatest = currentVerNumber >= incomingVerNumber
                }
            }else {
                v = res.first { !it.tag_name.contains("beta", true) }
                val incomingVerNumber = v.tag_name.removePrefix("v").tagNameToVersionNumber()

                //if current version is beta but wants to downgrade to stable, allow it
                isInLatest = if (currentVersion.contains("beta", true)) {
                    false
                }else {
                    currentVerNumber >= incomingVerNumber
                }
            }

            if (skippedVersions.contains(v.tag_name)) isInLatest = true
            if (isInLatest) return Result.failure(Error(context.getString(R.string.you_are_in_latest_version)))
            return Result.success(v)
        }catch (e: Exception){
            e.printStackTrace()
            return Result.failure(e)
        }
    }

    fun getGithubReleases(): List<GithubRelease> {
        // AK Grab: this must never point at upstream, or the app would offer to install YTDLnis
        // over AK Grab. It points at the repo the app is actually released from - ak-grab - and not
        // at ak-grab-app, which holds the source and has never carried a release: the check was
        // reading a repository with no releases in it, so the in-app update could only ever answer
        // "up to date". Drafts are excluded by GitHub's own API, so the 4.1.0 draft is invisible
        // here until it is published, and the 3.0.71 tags on this repo sort below 4.x in
        // tagNameToVersionNumber, so they are never offered as an update to a 4.x install.
        val url = "https://api.github.com/repos/abdulrahm3nkhalil/ak-grab/releases"
        val conn: HttpURLConnection
        var json = listOf<GithubRelease>()
        try {
            val req = URL(url)
            conn = req.openConnection() as HttpURLConnection
            conn.requestMethod = "GET"
            conn.connectTimeout = 10000
            conn.readTimeout = 5000
            if (conn.responseCode < 300) {
                val myType = object : TypeToken<List<GithubRelease>>() {}.type
                json = Gson().fromJson(InputStreamReader(conn.inputStream), myType)
            }
            conn.disconnect()
        } catch (e: Exception) {
            Log.e(tag, e.toString())
        }
        return json
    }

    data class YTDLPUpdateResponse (
        val status: YTDLPUpdateStatus,
        val message: String = ""
    )

    enum class YTDLPUpdateStatus {
        DONE, ALREADY_UP_TO_DATE, PROCESSING, ERROR
    }

    suspend fun updateYTDL(c: String? = null) : YTDLPUpdateResponse =
        withContext(Dispatchers.IO){
            val sharedPreferences = PreferenceManager.getDefaultSharedPreferences(context)
            if (updatingYTDL) {
                return@withContext YTDLPUpdateResponse(YTDLPUpdateStatus.PROCESSING)
            }

            updatingYTDL = true

            try {
                val channel = if (c.isNullOrBlank()) sharedPreferences.getString("ytdlp_source", "stable") else c

                val response = when(channel) {
                    "stable", "nightly", "master" -> {
                        // AK Grab: an engine update can break downloads with nobody touching the
                        // app, so keep the working binary and prove the new one actually runs before
                        // accepting it. Two things made the first version of this useless:
                        //  * the check asked RuntimeManager.version(), which reads the dlpVersion
                        //    preference the updater itself writes on the way out. It answered
                        //    "healthy" every time, whatever the new binary did. The check is now the
                        //    engine answering --version, which is the failure it was written for.
                        //  * the backup was written next to the binary, inside the ytdlp directory
                        //    that updateYTDL deletes, so there was never anything to restore. It
                        //    lives in its own directory now, which the update never touches.
                        val engineBin = RuntimeManager.getInstance().ytdlpPath
                        val engineBackup = File(File(context.noBackupFilesDir, "engine-backup"), "yt-dlp.bak")
                        val hadBackup = engineBin != null && engineBin.exists() && runCatching {
                            engineBackup.parentFile?.mkdirs()
                            engineBin.copyTo(engineBackup, overwrite = true)
                        }.isSuccess

                        val res = RuntimeManager.getInstance().updateYTDL(context, channelMap[channel]!!)
                        if (res != RuntimeManager.UpdateStatus.DONE) {
                            YTDLPUpdateResponse(YTDLPUpdateStatus.ALREADY_UP_TO_DATE)
                        }else {
                            AkEngine.forget()
                            val healthy = AkEngine.ready(context)

                            if (!healthy) {
                                val restored = hadBackup && engineBin != null &&
                                        engineBackup.exists() &&
                                        runCatching { engineBackup.copyTo(engineBin, overwrite = true) }.isSuccess
                                if (restored) AkEngine.forget()
                                YTDLPUpdateResponse(
                                    YTDLPUpdateStatus.ERROR,
                                    if (restored) "The engine update failed its check. Rolled back to the previous yt-dlp."
                                    else "The engine update failed its check and there was no backup to restore."
                                )
                            } else {
                                runCatching { engineBackup.delete() }
                                val version = RuntimeManager.getInstance().version(context)
                                YTDLPUpdateResponse(YTDLPUpdateStatus.DONE, "Updated yt-dlp to ${channel}@${version}")
                            }
                        }
                    }
                    else -> {
                        val request = YTDLRequest(emptyList())
                        request.addOption("--update-to", "$channel")

                        val res = RuntimeManager.getInstance().execute(request)
                        val out = res.out.lines().last { it.isNotBlank() }

                        when {
                            out.contains("ERROR") -> YTDLPUpdateResponse(YTDLPUpdateStatus.ERROR, out)
                            out.contains("yt-dlp is up to date") -> YTDLPUpdateResponse(YTDLPUpdateStatus.ALREADY_UP_TO_DATE, out)
                            else -> YTDLPUpdateResponse(YTDLPUpdateStatus.DONE, out)
                        }
                    }
                }

                if (response.status == YTDLPUpdateStatus.DONE || response.status == YTDLPUpdateStatus.ALREADY_UP_TO_DATE) {
                    sharedPreferences.edit().putLong(YTDLP_LAST_CHECK_KEY, System.currentTimeMillis()).apply()
                }
                response
            } finally {
                updatingYTDL = false
            }
        }

    @SuppressLint("Range", "UnspecifiedRegisterReceiverFlag")
    suspend fun downloadReleaseApk(release: GithubRelease, onProgress: (Long) -> Unit) : Result<File> {
        return withContext(Dispatchers.IO) {
            try {
                val releaseVersion = release.assets.firstOrNull {
                    it.name.contains(Build.SUPPORTED_ABIS[0])
                    && !it.name.contains("foss")
                    && !it.name.contains("izzy")
                }!!
                File(FileUtil.getDefaultApksPath()).mkdirs()
                val tempApk = File(FileUtil.getDefaultApksPath(), "${releaseVersion.browser_download_url.split("/").last()}")

                //download
                val request = Request.Builder()
                    .url(releaseVersion.browser_download_url)
                    .build()

                val response = sharedClient.newCall(request).execute()
                if (!response.isSuccessful) {
                    return@withContext Result.failure(Throwable(response.body.string()))
                }

                val body = response.body
                val totalBytes = body.contentLength()
                var bytesDownloaded = 0L

                body.byteStream().use { inputStream ->
                    tempApk.outputStream().use { outputStream ->
                        val buffer = ByteArray(8192) // 8KB buffer
                        var bytesRead: Int

                        while (inputStream.read(buffer).also { bytesRead = it } != -1) {
                            if (!isActive) throw CancellationException("Download cancelled by user")

                            outputStream.write(buffer, 0, bytesRead)
                            bytesDownloaded += bytesRead

                            // Calculate percentage
                            val progress = ((bytesDownloaded * 100) / totalBytes)
                            onProgress(progress)
                        }
                    }
                }

                Result.success(tempApk)
            } catch (e: Exception) {
                Result.failure(e)
            }
        }
    }

    companion object {
        const val APP_LAST_CHECK_KEY = "app_last_update_check"

        /** The last engine update's outcome and when it happened, for the updating card to show. */
        const val YTDLP_LAST_UPDATE_RESULT_KEY = "ytdlp_last_update_result"
        const val YTDLP_LAST_UPDATE_AT_KEY = "ytdlp_last_update_at"

        /** One check a day: GitHub allows 60 unauthenticated requests an hour per IP. */
        const val APP_CHECK_INTERVAL_MS = 24L * 60L * 60L * 1000L

        /**
         * One default for engine auto-update, read by both the launch path and the settings card.
         *
         * They used to disagree - false at launch, true in the card - so with nothing stored the
         * app said auto-update was on and did not update. On, chosen not specified: a stale engine
         * is the failure that actually stops the app working, and a stale card is only a lie.
         */
        const val AUTO_UPDATE_YTDLP_DEFAULT = true
        const val YTDLP_LAST_CHECK_KEY = "ytdlp_last_update_check"
        var updatingYTDL = false
        var updatingApp = false
    }
}