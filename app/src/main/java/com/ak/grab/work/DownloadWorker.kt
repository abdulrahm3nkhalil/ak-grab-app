package com.ak.grab.work

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.util.Log
import android.widget.Toast
import androidx.preference.PreferenceManager
import androidx.work.ForegroundInfo
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.afollestad.materialdialogs.utils.MDUtil.getStringArray
import com.ak.grab.App
import com.ak.grab.MainActivity
import com.ak.grab.R
import com.ak.grab.core.RuntimeManager
import com.ak.grab.database.DBManager
import com.ak.grab.database.enums.DownloadType
import com.ak.grab.database.models.HistoryItem
import com.ak.grab.database.models.LogItem
import com.ak.grab.database.repository.DownloadRepository
import com.ak.grab.database.repository.LogRepository
import com.ak.grab.database.repository.ResultRepository
import com.ak.grab.util.LocaleUtil
import com.ak.grab.util.AlarmScheduler
import com.ak.grab.util.Extensions.fixYtdlpPath
import com.ak.grab.util.Extensions.getMediaDuration
import com.ak.grab.util.Extensions.toStringDuration
import com.ak.grab.util.FileUtil
import com.ak.grab.util.PermissionPrompts
import com.ak.grab.util.NotificationUtil
import com.ak.grab.util.WorkerEventBus
import com.ak.grab.util.extractors.ytdlp.YTDLPUtil
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.security.MessageDigest
import java.util.Locale
import kotlin.collections.addAll
import kotlin.random.Random

class DownloadWorker(
    private val context: Context,
    workerParams: WorkerParameters
) : YTDLPCoroutineWorker(context, workerParams) {

    override suspend fun getForegroundInfo(): ForegroundInfo {
        val workNotif = NotificationUtil(App.Companion.instance).createDefaultWorkerNotification()

        return ForegroundInfo(
            1000000000,
            workNotif,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            } else {
                0
            },
        )
    }



    @OptIn(ExperimentalStdlibApi::class)
    @SuppressLint("RestrictedApi")
    override suspend fun runWork(): Result {
        // Every download ends here, whatever started it: the card, a re-download from history, a
        // queue resumed at boot, a scheduled start. The engine is copied out of the APK on first
        // launch, and waiting here is what makes the guarantee true for all of them - retrying
        // rather than failing, so a slow first copy costs a few seconds and shows nobody an error.
        if (!RuntimeManager.awaitReady()) {
            android.util.Log.i("AKGRAB_WORK", "the engine is not ready yet; retrying")
            return Result.retry()
        }
        val workManager = WorkManager.Companion.getInstance(context)
        // A stop is final: nothing may run this item again. Everything else is a wait.
        if (isStopped) {
            // A stopped worker used to leave its row at Active and say so in one log line nobody reads.
            // The queue then showed a download that would never move and the person waited on it -
            // the same shape as the wedge that held two gate runs. The row is told the truth instead,
            // in the shape every other failure takes, so it keeps the Retry the row already offers and
            // the shade gets the same errored card as any other failure.
            runCatching {
                val stoppedDb = DBManager.getInstance(context)
                val stoppedMessage = context.getString(R.string.ak_download_stopped)
                val stoppedNotifs = NotificationUtil(App.Companion.instance)
                stoppedDb.downloadDao.getActiveDownloadsList().forEach { item ->
                    item.status = DownloadRepository.Status.Error.toString()
                    stoppedDb.downloadDao.update(item)
                    runCatching {
                        stoppedNotifs.cancelDownloadNotification(item.id.toInt())
                        stoppedNotifs.createDownloadErrored(
                            item.id,
                            item.title.ifEmpty { item.url },
                            stoppedMessage,
                            null,
                            context.resources
                        )
                    }
                }
            }.onFailure {
                android.util.Log.i("AKGRAB_WORK", "start refused stopped=true, and the rows could not be told: ${it.message}")
            }
            android.util.Log.i("AKGRAB_WORK", "start refused stopped=true")
            return Result.Failure()
        }
        // One item at a time, decided in this process: see AkDownloadGate. WorkManager's own RUNNING
        // count was both too eager (two queued items refused each other) and too forgetful (a record
        // left RUNNING by a killed process blocked every later worker).
        if (!AkDownloadGate.tryEnter()) {
            android.util.Log.i("AKGRAB_WORK", "start deferred: an item is already being processed; retrying")
            return Result.retry()
        }
        try {
        android.util.Log.i(
            "AKGRAB_WORK",
            "start id=${this@DownloadWorker.id} priority=${inputData.getLongArray("priority_item_ids")?.size ?: 0} " +
                "continueAfter=${inputData.getBoolean("continue_after_priority_ids", true)}"
        )

        setForegroundSafely()

        val parentContext = currentCoroutineContext()
        val workerScope = CoroutineScope(
            parentContext + Dispatchers.IO + SupervisorJob(parentContext[Job.Key])
        )

        val notificationUtil = NotificationUtil(App.Companion.instance)
        val dbManager = DBManager.Companion.getInstance(context)
        val dao = dbManager.downloadDao
        val historyDao = dbManager.historyDao
        val commandTemplateDao = dbManager.commandTemplateDao
        val logRepo = LogRepository(dbManager.logDao)
        val resultRepo = ResultRepository(dbManager.resultDao, commandTemplateDao, context)
        val ytdlpUtil = YTDLPUtil(context, commandTemplateDao)
        val handler = Handler(Looper.getMainLooper())
        val alarmScheduler = AlarmScheduler(context)
        val sharedPreferences = PreferenceManager.getDefaultSharedPreferences(context)
        val time = System.currentTimeMillis() + 6000
        val priorityItemIDs = (inputData.getLongArray("priority_item_ids") ?: longArrayOf()).toMutableList()
        val continueAfterPriorityIds = inputData.getBoolean("continue_after_priority_ids", true)
        val queuedItems = if (priorityItemIDs.isEmpty()) {
            dao.getQueuedScheduledDownloadsUntil(time)
        }else {
            dao.getQueuedScheduledDownloadsUntilWithPriority(time, priorityItemIDs)
        }

        // this is needed for observe sources call, so it wont create result items
        // [removed]
        //val createResultItem = inputData.getBoolean("createResultItem", true)

        val confTmp = Configuration(context.resources.configuration)
        confTmp.setLocale(LocaleUtil.currentLocale())
        val metrics = DisplayMetrics()
        val resources = Resources(context.assets, metrics, confTmp)

        val openQueueIntent = Intent(context, MainActivity::class.java)
        openQueueIntent.setAction(Intent.ACTION_VIEW)
        openQueueIntent.putExtra("destination", "Queue")
        val openDownloadQueue = PendingIntent.getActivity(
            context,
            1000000000,
            openQueueIntent,
            PendingIntent.FLAG_IMMUTABLE
        )

        val downloadDelay = sharedPreferences.getString("download_delay", "0-0")!!
        val minDelay = downloadDelay.split("-")[0].toFloat()
        val maxDelay = downloadDelay.split("-")[1].toFloat()
        val hasDownloadDelay = minDelay > 0 || maxDelay > 0

        queuedItems.collectLatest { items ->
            if (this@DownloadWorker.isStopped) return@collectLatest

            runningYTDLInstances.clear()
            val activeDownloads = dao.getActiveDownloadsList()
            activeDownloads.forEach {
                runningYTDLInstances.add(it.id)
            }

            val running = ArrayList(runningYTDLInstances)
            val useScheduler = sharedPreferences.getBoolean("use_scheduler", false)
            // Every cancel below stops the whole download with nothing on disk to show for it, so
            // each one says which branch it took and what it saw, and the emission itself is
            // logged: a worker that stops five seconds in is otherwise indistinguishable from one
            // that never started.
            android.util.Log.i(
                "AKGRAB_WORK",
                "emit items=${items.size} running=${running.size} priority=${priorityItemIDs.size} " +
                    "continueAfter=${continueAfterPriorityIds} useScheduler=$useScheduler " +
                    "statuses=" + items.joinToString(",") { "${it.id}:${it.status}:${it.downloadStartTime}" } +
                    " table=" + dao.recentStatuses().joinToString(",")
            )
            if (items.isEmpty() && running.isEmpty()) {
                android.util.Log.i("AKGRAB_WORK", "cancel reason=empty-queue items=0 running=0")
                WorkManager.Companion.getInstance(context).cancelWorkById(this@DownloadWorker.id)
                return@collectLatest
            }

            if (useScheduler){
                if (items.none{it.downloadStartTime > 0L} && running.isEmpty() && !alarmScheduler.isDuringTheScheduledTime()) {
                    android.util.Log.i("AKGRAB_WORK", "cancel reason=scheduler none-scheduled running=0 outside-window")
                    WorkManager.Companion.getInstance(context).cancelWorkById(this@DownloadWorker.id)
                    return@collectLatest
                }
            }

            if (priorityItemIDs.isEmpty() && !continueAfterPriorityIds) {
                android.util.Log.i("AKGRAB_WORK", "cancel reason=no-priority priority=0 continueAfter=false")
                WorkManager.Companion.getInstance(context).cancelWorkById(this@DownloadWorker.id)
                return@collectLatest
            }

            var concurrentDownloads = sharedPreferences.getInt("concurrent_downloads", 1) - running.size
            if (hasDownloadDelay) {
                concurrentDownloads = 1 - running.size
            }

            val eligibleDownloads = if (priorityItemIDs.isNotEmpty()) {
                val tmp = priorityItemIDs.take(concurrentDownloads)
                items.filter { it.id !in running && tmp.contains(it.id) }
            }else{
                items.take(concurrentDownloads).filter {  it.id !in running }
            }

            eligibleDownloads.forEach{downloadItem ->
                priorityItemIDs.remove(downloadItem.id)

                val notification = notificationUtil.createDownloadServiceNotification(openDownloadQueue, downloadItem.title.ifEmpty { downloadItem.url })
                notificationUtil.notify(downloadItem.id.toInt(), notification)

                workerScope.launch {
                    val processDownloadBlock : suspend () -> Unit = {

                        downloadItem.status = DownloadRepository.Status.Active.toString()
                        dao.update(downloadItem)

                        if (hasDownloadDelay) {
                            val delaySec = if (minDelay >= maxDelay) minDelay else Random.Default.nextFloat() * (maxDelay - minDelay) + minDelay
                            if (delaySec > 0) {

                                workerScope.launch {
                                    delay(1000L)
                                    WorkerEventBus.post(
                                        WorkerProgress(
                                            0,
                                            context.getString(R.string.waiting_download_delay, "%.2f".format(delaySec)),
                                            downloadItem.id,
                                            downloadItem.logID
                                        )
                                    )
                                }

                                delay((delaySec * 1000).toLong())
                            }
                        }

                        val request = ytdlpUtil.buildYTDLRequest(downloadItem)

                        // DISABLED BECAUSE YT_DLP CONSIDERS DOWNLOAD FAILURE IF -U PART FAILS, ytdlnis #1043
    //                    val updateYTDLP = sharedPreferences.getBoolean("update_ytdlp_while_downloading", false)
    //                    if (updateYTDLP) {
    //                        request.addOption("-U")
    //                    }

                        downloadItem.status = DownloadRepository.Status.Active.toString()
                        CoroutineScope(Dispatchers.IO).launch {
                            delay(1500)
                            //update item if its incomplete
                            resultRepo.updateDownloadItem(downloadItem)?.apply {
                                val status = dao.checkStatus(this.id)
                                if (status == DownloadRepository.Status.Active) {
                                    dao.updateWithoutUpsert(this)
                                }
                            }
                        }

                        val cacheDir = FileUtil.getCacheDownloadsPath(context)
                        val tempFileDir = File(cacheDir, downloadItem.id.toString())
                        tempFileDir.delete()
                        tempFileDir.mkdirs()

                        val downloadLocation = downloadItem.downloadPath
                        val keepCache = sharedPreferences.getBoolean("keep_cache", false)
                        val logDownloads = sharedPreferences.getBoolean(
                            "log_downloads",
                            false
                        ) && !downloadItem.incognito

                        val targetDir = File(FileUtil.formatPath(downloadItem.downloadPath))
                        val cacheDownloads = sharedPreferences.getBoolean("cache_downloads", true)
                        val writtenPath = downloadItem.type == DownloadType.command && downloadItem.format.format_note.contains("-P ")
                        val writeDirectly = writtenPath || (!cacheDownloads && targetDir.canWrite())


                        val commandString = ytdlpUtil.parseYTDLRequestString(request)
                        val initialLogDetails = "Downloading:\n" +
                                "Title: ${downloadItem.title}\n" +
                                "URL: ${downloadItem.url}\n" +
                                "Type: ${downloadItem.type}\n" +
                                "Command:\n$commandString \n\n"
                        val logString = StringBuilder(initialLogDetails)
                        val logItem = LogItem(
                            0,
                            downloadItem.title.ifBlank { downloadItem.playlistTitle.ifEmpty { downloadItem.url } },
                            logString.toString(),
                            downloadItem.format,
                            downloadItem.type,
                            System.currentTimeMillis(),
                        )


                        runBlocking {
                            if (logDownloads) logItem.id = logRepo.insert(logItem)
                            downloadItem.logID = logItem.id
                            dao.update(downloadItem)
                        }

                        // The info.json exists when the request is built and is gone when yt-dlp
                        // opens it. This line splits that window at the process boundary: if it is
                        // here, the app still had it when the worker started and something inside
                        // the run removes it; if it is not, it went before the worker ever ran.
                        runCatching {
                            request.getArguments("--load-info-json")?.firstOrNull()?.let { path ->
                                val f = java.io.File(path)
                                android.util.Log.d(
                                    "AKINFO",
                                    "worker-pre-exec pid=${android.os.Process.myPid()} path=$path " +
                                        "exists=${f.exists()} size=${f.length()}"
                                )
                            }
                        }
                        // The engine is yt-dlp with its own Python and ffmpeg inside the APK; when one
                        // of those is missing the download produces nothing at all and the row just
                        // sits there. This says so in words a person can act on, and logs it.
                        if (!com.ak.grab.util.AkEngine.ready(context)) {
                            android.util.Log.e(
                                "AKDOWN",
                                "engine=incomplete item=${downloadItem.id} url=${downloadItem.url}"
                            )
                            WorkerEventBus.post(
                                WorkerProgress(
                                    -1,
                                    context.getString(com.ak.grab.R.string.ak_engine_missing),
                                    downloadItem.id,
                                    downloadItem.logID
                                )
                            )
                        }
                        runCatching {
                            RuntimeManager.getInstance().destroyProcessById(downloadItem.id.toString())
                            // A download that is still running and a download that has stopped moving look
                            // the same from the queue's side: one row Active, everything else refused with
                            // "start refused running=true". Run 52722414487 left one item Active for nine
                            // minutes and no log line said what it was doing. This one does, every ten
                            // seconds, with the engine's own last line.
                            var lastBeat = 0L
                            android.util.Log.i(
                                "AKHEART",
                                "start id=${downloadItem.id} type=${downloadItem.type} url=${downloadItem.url}"
                            )
                            RuntimeManager.getInstance().execute(
                                request = request,
                                processId = downloadItem.id.toString(),
                                redirectErrorStream = true,
                                usingCacheDir = true
                            ) { progress, _, line ->
                                val now = System.currentTimeMillis()
                                if (now - lastBeat >= 10_000L) {
                                    lastBeat = now
                                    android.util.Log.i(
                                        "AKHEART",
                                        "id=${downloadItem.id} progress=${progress.toInt()} last=${line.take(200)}"
                                    )
                                }
                                WorkerEventBus.post(
                                    WorkerProgress(
                                        progress.toInt(),
                                        line,
                                        downloadItem.id,
                                        downloadItem.logID
                                    )
                                )
                                val title: String = downloadItem.title.ifEmpty { downloadItem.url }
                                notificationUtil.updateDownloadNotification(
                                    downloadItem.id.toInt(),
                                    line, progress.toInt(), 0, title,
                                    NotificationUtil.Companion.DOWNLOAD_SERVICE_CHANNEL_ID,
                                    downloadItem.type.name,
                                    downloadItem.container
                                )
                                CoroutineScope(Dispatchers.IO).launch {
                                    if (logDownloads) {
                                        logRepo.update(line, logItem.id)
                                    }
                                    logString.append("$line\n")
                                }
                            }
                        }.onSuccess {
                            notificationUtil.clearNotificationThrottleState(downloadItem.id.toInt())
                            resultRepo.updateDownloadItem(downloadItem)?.apply {
                                dao.updateWithoutUpsert(this)
                            }
                            //val wasQuickDownloaded = resultDao.getCountInt() == 0
                            runBlocking {
                                var finalPaths = mutableListOf<String>()

                                //after move paths
                                WorkerEventBus.post(
                                    WorkerProgress(
                                        100,
                                        "Scanning Files",
                                        downloadItem.id,
                                        downloadItem.logID
                                    )
                                )
                                val outputSequence = it.out.split("\n")

                                if (writeDirectly) {
                                    val fromAfterMove = outputSequence.asSequence()
                                        .filter { o -> o.startsWith("'/storage") }
                                    val fromSplitChapters = outputSequence.asSequence()
                                        .filter { o -> o.startsWith("[SplitChapters]") && o.contains("Destination: ") }
                                        .map { o -> o.substringAfter("Destination: ") }

                                    val moveFilesRegex = Regex("""^\[MoveFiles]\s+Moving file ".*" to "(.*)"\s*$""")
                                    val fromMoveFiles = outputSequence.asSequence()
                                        .mapNotNull { moveFilesRegex.find(it)?.groupValues?.get(1) }

                                    finalPaths = (fromAfterMove + fromSplitChapters + fromMoveFiles)
                                        .map { o -> o.trim().removeSurrounding("'").removeSurrounding("\"") }
                                        .map { o -> o.fixYtdlpPath() }
                                        .filter { o -> o.isNotBlank() }
                                        .distinct()
                                        .toMutableList()
                                }

                                //move files manually if external provider
                                try {
                                    val otherPaths = withContext(Dispatchers.IO) {
                                        FileUtil.moveFile(
                                            tempFileDir.absoluteFile,
                                            context,
                                            downloadLocation,
                                            keepCache
                                        ) { p ->
                                            WorkerEventBus.post(
                                                WorkerProgress(
                                                    p,
                                                    "Moving file to ${
                                                        FileUtil.formatPath(downloadLocation)
                                                    }",
                                                    downloadItem.id,
                                                    downloadItem.logID
                                                )
                                            )
                                        }
                                    }.filter { p -> !p.matches("\\.(description)|(txt)\$".toRegex()) }
                                        .toMutableList()

                                    android.util.Log.i(
                                        "AKGRAB_MOVE",
                                        "tempDir=${tempFileDir.absolutePath} dest=${FileUtil.formatPath(downloadLocation)} moved=$otherPaths"
                                    )
                                    if (otherPaths.isNotEmpty()) {
                                        WorkerEventBus.post(
                                            WorkerProgress(
                                                100,
                                                "Moved file to ${
                                                    FileUtil.formatPath(
                                                        downloadLocation
                                                    )
                                                }",
                                                downloadItem.id,
                                                downloadItem.logID
                                            )
                                        )
                                    }

                                    finalPaths.addAll(otherPaths)

                                } catch (e: Exception) {
                                    e.printStackTrace()
                                    if (e.message?.isNotBlank() == true) {
                                        handler.postDelayed({
                                            Toast.makeText(
                                                context,
                                                e.message,
                                                Toast.LENGTH_SHORT
                                            )
                                                .show()
                                        }, 1000)
                                    }

                                }

                                val nonMediaExtensions = mutableListOf<String>().apply {
                                    addAll(context.getStringArray(R.array.thumbnail_containers_values))
                                    addAll(
                                        context.getStringArray(R.array.sub_formats_values)
                                            .filter { it.isNotBlank() })
                                    add("description")
                                    add("txt")
                                }
                                finalPaths = finalPaths.filter { path ->
                                    !nonMediaExtensions.any {
                                        path.endsWith(it)
                                    }
                                }.distinct().toMutableList()
                                finalPaths.sortBy { p -> File(p).lastModified() }

                                // the staged files become MediaStore items and the staged copies go
                                // away, so what history remembers is the item's own location
                                // the first download is the moment the notification permission
                                // becomes worth asking for, not a welcome screen
                                PreferenceManager.getDefaultSharedPreferences(context).edit()
                                    .putBoolean(PermissionPrompts.pendingNotifications(), true)
                                    .apply()

                                val destinationType = when (downloadItem.type) {
                                    DownloadType.audio -> "audio"
                                    DownloadType.video -> "video"
                                    else -> "other"
                                }
                                // one answer for where this container really goes: a gif is an
                                // image and lands in Pictures, and the notification names the same
                                // folder the file is in
                                val publishDest = FileUtil.effectiveDestination(
                                    context, destinationType, downloadItem.container
                                )
                                val stagedPaths = finalPaths.toList()
                                val published = FileUtil.publishToMediaStore(
                                    finalPaths,
                                    context,
                                    publishDest
                                )
                                // what the worker thinks it published, and where: a file that stays
                                // in staging after this line is a publish that refused it, not a
                                // download that never happened
                                android.util.Log.i(
                                    "AKGRAB_MOVE",
                                    "published dest=$publishDest staged=${stagedPaths.size} paths=$published"
                                )
                                // A download is only finished when a file a person can open exists.
                                // When the media library takes none of what was downloaded, the row
                                // goes to Error with the reason instead of being deleted under a
                                // "download finished" notification, and the file that did arrive is
                                // left where it is.
                                finalPaths = published.toMutableList()
                                val publishRefused = com.ak.grab.util.AkPublish
                                    .refused(stagedPaths, published)
                                if (publishRefused) {
                                    val message = context.getString(
                                        R.string.download_not_saved,
                                        publishDest
                                    )
                                    Log.e(
                                        "AKGRAB_WORK",
                                        "publish refused id=${downloadItem.id} dest=$publishDest " +
                                            "staged=${stagedPaths.size}"
                                    )
                                    downloadItem.status = DownloadRepository.Status.Error.toString()
                                    withContext(Dispatchers.IO) { dao.update(downloadItem) }
                                    withContext(Dispatchers.Main) {
                                        notificationUtil.cancelDownloadNotification(downloadItem.id.toInt())
                                        notificationUtil.createDownloadErrored(
                                            downloadItem.id,
                                            downloadItem.title.ifEmpty { downloadItem.url },
                                            message,
                                            downloadItem.logID,
                                            resources
                                        )
                                    }
                                    WorkerEventBus.post(
                                        WorkerProgress(100, message, downloadItem.id, downloadItem.logID)
                                    )
                                }

                                FileUtil.deleteConfigFiles(request)

                                //put download in history
                                if (!downloadItem.incognito) {
                                    if (request.hasOption("--download-archive") && finalPaths.isEmpty()) {
                                        handler.postDelayed({
                                            Toast.makeText(
                                                context,
                                                resources.getString(R.string.download_already_exists),
                                                Toast.LENGTH_LONG
                                            ).show()
                                        }, 100)
                                    } else {
                                        if (finalPaths.isNotEmpty()) {
                                            val unixTime = System.currentTimeMillis() / 1000
                                            finalPaths.first().apply {
                                                var duration = downloadItem.duration
                                                val d = FileUtil.mediaDuration(context, this)
                                                if (d > 0) duration = d.toStringDuration(Locale.US)

                                                downloadItem.format.filesize = FileUtil.length(this)
                                                downloadItem.format.container =
                                                    FileUtil.fileName(this).substringAfterLast('.', "")
                                                downloadItem.duration = duration
                                            }

                                            val historyItem = HistoryItem(
                                                0,
                                                downloadItem.url,
                                                downloadItem.title.ifEmpty { downloadItem.playlistTitle },
                                                downloadItem.author,
                                                downloadItem.duration,
                                                downloadItem.thumb,
                                                downloadItem.type,
                                                unixTime,
                                                finalPaths,
                                                downloadItem.website,
                                                downloadItem.format,
                                                downloadItem.format.filesize,
                                                downloadItem.id,
                                                commandString
                                            )
                                            historyDao.insert(historyItem)
                                        }
                                    }
                                }

                                if (!publishRefused) {
                                    withContext(Dispatchers.Main) {
                                        notificationUtil.cancelDownloadNotification(downloadItem.id.toInt())
                                        notificationUtil.createDownloadFinished(
                                            downloadItem.id,
                                            downloadItem.title,
                                            downloadItem.type,
                                            if (finalPaths.isEmpty()) null else finalPaths,
                                            resources,
                                            downloadItem.container
                                        )
                                    }
                                }

                                //                            if (wasQuickDownloaded && createResultItem){
                                //                                runCatching {
                                //                                    eventBus.post(WorkerProgress(100, "Creating Result Items", downloadItem.id))
                                //                                    runBlocking {
                                //                                        infoUtil.getFromYTDL(downloadItem.url).forEach { res ->
                                //                                            if (res != null) {
                                //                                                resultDao.insert(res)
                                //                                            }
                                //                                        }
                                //                                    }
                                //                                }
                                //                            }

                                // The row is deleted on success, so a deleted row is the only trace a
                                // finished download leaves in the queue: without this line the log
                                // says "the row vanished" and cannot say whether it landed or not.
                                android.util.Log.i(
                                    "AKGRAB_WORK",
                                    "done id=${downloadItem.id} files=${finalPaths.size} " +
                                        "paths=${finalPaths.joinToString(",")}"
                                )
                                // a refused publish keeps its row, in Error, with the reason on it
                                if (!publishRefused) dao.delete(downloadItem.id)

                                if (logDownloads) {
                                    logRepo.update(initialLogDetails + it.out, logItem.id, true)
                                }
                            }

                        }.onFailure {
                            notificationUtil.clearNotificationThrottleState(downloadItem.id.toInt())
                            FileUtil.deleteConfigFiles(request)
                            withContext(Dispatchers.Main) {
                                notificationUtil.cancelDownloadNotification(downloadItem.id.toInt())
                            }
                            if (this@DownloadWorker.isStopped) return@onFailure
                            if (it is RuntimeManager.CanceledException) return@onFailure
                            if (it.message?.contains("JSONDecodeError") == true) {
                                val cachePath = FileUtil.getInfoJsonPath(context)
                                val infoJsonName = MessageDigest.getInstance("MD5")
                                    .digest(downloadItem.url.toByteArray()).toHexString()
                                FileUtil.deleteFile("${cachePath}/${infoJsonName}.info.json")
                            }

                            if (logDownloads) {
                                logRepo.update(it.message ?: "", logItem.id)
                            } else {
                                logString.append("${it.message ?: it.stackTraceToString()}\n")
                                logItem.content = logString.toString()
                                val logID = logRepo.insert(logItem)
                                downloadItem.logID = logID
                            }


                            tempFileDir.delete()

                            Log.e(TAG, context.getString(R.string.failed_download), it)
                            // stderr is merged into stdout for this process, so the exception's
                            // message is empty and the only place the reason exists is the output
                            // the download collected. Say the tail of it here, or a failed
                            // download is a blank line in the log and nothing else.
                            // logcat cuts a single line at about 4kB, so one 1500-character line
                            // was losing the end of the traceback - the exception line, which is
                            // the only part that names the fault. It is written in chunks now, each
                            // short enough to survive, so the reason is readable in the artifact.
                            val tail = logString.toString().takeLast(3000)
                            android.util.Log.e(
                                "AKGRAB_WORK",
                                "download failed id=${downloadItem.id} type=${it::class.java.simpleName} " +
                                    "message=[${it.message}] output tail in ${(tail.length + 499) / 500} chunks:"
                            )
                            tail.chunked(500).forEachIndexed { index, chunk ->
                                android.util.Log.e("AKGRAB_WORK", "tail[${index + 1}] $chunk")
                            }
                            notificationUtil.cancelDownloadNotification(downloadItem.id.toInt())

                            downloadItem.status = DownloadRepository.Status.Error.toString()
                            runBlocking {
                                dao.update(downloadItem)
                            }

                            notificationUtil.createDownloadErrored(
                                downloadItem.id,
                                downloadItem.title.ifEmpty { downloadItem.url },
                                it.message,
                                downloadItem.logID,
                                resources
                            )

                            WorkerEventBus.post(
                                WorkerProgress(
                                    100,
                                    it.toString(),
                                    downloadItem.id,
                                    downloadItem.logID
                                )
                            )
                        }
                    }

                    if (hasDownloadDelay) {
                        downloadLock.withLock {
                            processDownloadBlock()
                        }
                    } else {
                        processDownloadBlock()
                    }
                }

            }

            if (eligibleDownloads.isNotEmpty()){
                eligibleDownloads.forEach {
                    it.status = DownloadRepository.Status.Active.toString()
                    priorityItemIDs.remove(it.id)
                }
                dao.updateMultiple(eligibleDownloads)
            }
        }

        return Result.success()
        } finally {
            AkDownloadGate.exit()
        }
    }



    companion object {
        val runningYTDLInstances: MutableList<Long> = mutableListOf()
        const val TAG = "DownloadWorker"
        private val downloadLock = Mutex()
    }

    class WorkerProgress(
        val progress: Int,
        val output: String,
        val downloadItemID: Long,
        val logItemID: Long?
    )

}