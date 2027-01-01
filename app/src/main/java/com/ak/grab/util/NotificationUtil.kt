package com.ak.grab.util

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.TaskStackBuilder
import android.content.Context
import android.content.Intent
import android.content.res.Resources
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.view.View
import android.widget.RemoteViews
import androidx.annotation.RequiresPermission
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import androidx.navigation.NavDeepLinkBuilder
import com.ak.grab.BuildConfig
import com.ak.grab.MainActivity
import com.ak.grab.R
import com.ak.grab.database.enums.DownloadType
import com.ak.grab.receiver.CancelDownloadNotificationReceiver
import com.ak.grab.receiver.CancelWorkReceiver
import com.ak.grab.receiver.PauseDownloadNotificationReceiver
import com.ak.grab.receiver.ResumeActivity
import com.ak.grab.util.Extensions.toBitmap
import java.io.File
import java.util.Locale
import kotlin.random.Random


class NotificationUtil(var context: Context) {
    private val downloadNotificationBuilder: NotificationCompat.Builder = NotificationCompat.Builder(context, DOWNLOAD_SERVICE_CHANNEL_ID)
    private val workerNotificationBuilder: NotificationCompat.Builder = NotificationCompat.Builder(context, DOWNLOAD_WORKER_CHANNEL_ID)
    private val commandDownloadNotificationBuilder: NotificationCompat.Builder = NotificationCompat.Builder(context, COMMAND_DOWNLOAD_SERVICE_CHANNEL_ID)
    private val finishedDownloadNotificationBuilder: NotificationCompat.Builder = NotificationCompat.Builder(context, DOWNLOAD_FINISHED_CHANNEL_ID)
    private val erroredDownloadNotificationBuilder: NotificationCompat.Builder = NotificationCompat.Builder(context, DOWNLOAD_ERRORED_CHANNEL_ID)
    private val miscDownloadNotificationBuilder: NotificationCompat.Builder = NotificationCompat.Builder(context, DOWNLOAD_MISC_CHANNEL_ID)

    private val notificationManager: NotificationManagerCompat = NotificationManagerCompat.from(context)
    private val resources: Resources = context.resources

    // A promoted ongoing notification is drawn by the platform's own Live Update layout, and the
    // frame the API 36 job takes shows that layout instead of the card. Which of the two a person
    // gets is a decision, not an accident, so the switch that picks it can be set for a run:
    // `adb shell am start ... --ez ak.promote false` posts the card without asking for promotion.
    private val canPostPromotedNotifications =
        Build.VERSION.SDK_INT >= 36 &&
            notificationManager.canPostPromotedNotifications() &&
            AkPromote.enabled(context)


    /**
     * The AK mark inside the progress ring, as the notification's large icon. One static drawable
     * per ten percent: RemoteViews cannot animate a custom ring without a service pushing frames,
     * so the ring shows the real number instead of spinning on its own.
     */
    private fun akRingIcon(progress: Int): android.graphics.Bitmap {
        val step = (progress.coerceIn(0, 100) / 10) * 10
        val ringRes = context.resources.getIdentifier("ic_ring_$step", "drawable", context.packageName)
        val ring = androidx.core.content.ContextCompat.getDrawable(
            context, if (ringRes != 0) ringRes else R.drawable.ic_ring_0
        )
        // At 100 the arc is closed and the check is drawn inside it, so the last frame of a download
        // says finished on its own - plenty of people only ever see that one. RemoteViews cannot
        // animate, so the ring's own ten-percent steps are the movement and this is its final step.
        val finished = progress.coerceIn(0, 100) >= 100
        // the coarse mark, not the launcher icon: at this size the 14 by 9 grid reads as a smudge,
        // and the same silhouette on 8 by 5 cells reads as cells. The insets are per axis because
        // the mark is wider than it is tall.
        val glyph = androidx.core.content.ContextCompat.getDrawable(
            context, if (finished) R.drawable.ak_check_accent else R.drawable.ak_mark_coarse
        )
        val size = (48 * context.resources.displayMetrics.density).toInt()
        val layer = android.graphics.drawable.LayerDrawable(arrayOf(ring, glyph)).apply {
            if (finished) {
                // the check drawable centres itself in the ring's own box
                setLayerInset(1, 0, 0, 0, 0)
            } else {
                val insetX = (size * 0.271f).toInt()
                val insetY = (size * 0.357f).toInt()
                setLayerInset(1, insetX, insetY, insetX, insetY)
            }
        }
        val bitmap = android.graphics.Bitmap.createBitmap(size, size, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bitmap)
        layer.setBounds(0, 0, size, size)
        layer.draw(canvas)
        return bitmap
    }

    /**
     * Debug-only, for one measurement run: `ak_notif_shift` picks how the card's left edge is
     * attempted inside the decorated container. 1 translates it by a deliberately huge amount, to
     * prove whether a drawing transform reaches the view at all; 2 sets a negative start margin,
     * which is a layout property and behaves differently under a clipping parent; 3 draws the fill
     * inset so the card sits with equal gaps. Release builds ignore all of it.
     */
    private fun applyShift(views: RemoteViews, id: Int) {
        if (!BuildConfig.DEBUG) return
        val mode = android.provider.Settings.Global.getInt(
            context.contentResolver, "ak_notif_shift", 0
        )
        // the run has to be able to tell "the shape did not move" from "the setting never arrived",
        // and the only way to know which is to print what was read, on every card that is built
        android.util.Log.d("AKNOTIF", "shift=$mode card=$id")
        val density = context.resources.displayMetrics.density
        when (mode) {
            1 -> views.setFloat(R.id.notif_card_root, "setTranslationX", -100f * density)
            2 -> views.setViewLayoutMargin(
                R.id.notif_card_root,
                RemoteViews.MARGIN_START,
                -50.7f,
                android.util.TypedValue.COMPLEX_UNIT_DIP
            )
            3 -> views.setInt(
                R.id.notif_card_root,
                "setBackgroundResource",
                R.drawable.bg_ak_notif_card_centred
            )
        }
    }

    private val progressSizeRegex = Regex("""([\d.]+)\s*([KMGT]?i?B)\s+of\s+([\d.]+)\s*([KMGT]?i?B)""")
    private val progressSpeedRegex = Regex("""at\s+([\d.]+)\s*([KMGT]?i?B)/s""")

    /**
     * The line under the title, in the render's form: "12.4 MB of 29.6 MB - 3.1 MB/s".
     *
     * The numbers come off the engine's own progress line, and the downloaded size is the reported
     * percentage applied to the reported total, so this line and the arc beside it are the same
     * number and cannot drift apart. When the line carries no sizes yet (the engine is still
     * working out the format) the engine's own words are shown instead of a made-up number.
     */
    private fun progressDetail(line: String, progress: Int, queue: Int, type: String = "", container: String = ""): String {
        val parts = mutableListOf<String>()
        if (queue > 1) parts += "${queue - 1} ${resources.getString(R.string.items_left)}"
        val size = progressSizeRegex.find(line)
        val total = size?.groupValues?.get(3)?.toDoubleOrNull()
        if (size != null && total != null) {
            val unit = size.groupValues[4].replace("i", "")
            val downloaded = total * progress.coerceIn(0, 100) / 100.0
            parts += resources.getString(
                R.string.notification_of,
                String.format(Locale.US, "%.1f %s", downloaded, unit),
                String.format(Locale.US, "%.1f %s", total, unit)
            )
            progressSpeedRegex.find(line)?.let { speed ->
                val unitSpeed = speed.groupValues[2].replace("i", "")
                val value = speed.groupValues[1].toDoubleOrNull()
                parts += resources.getString(
                    R.string.notification_speed,
                    if (value != null) String.format(Locale.US, "%.1f %s", value, unitSpeed)
                    else "${speed.groupValues[1]} $unitSpeed"
                )
            }
        } else {
            // the engine's line here is a banner or a storage path, neither of which is a true thing
            // to tell a user about this download; what is true depends on where the download is
            parts += stageLine(line, type, progress, container)
        }
        return parts.joinToString(" \u00b7 ")
    }

    /**
     * What the card says once the bytes have stopped moving. "Saving to Movies / AK Grab" is true
     * while the file is being moved, muxed or published; anything else the engine says at that
     * point is a banner or a path, so the card says it is finishing instead. A storage path is
     * never printed, and neither is a string that would only be shown truncated.
     */
    private fun stageLine(line: String, type: String, progress: Int, container: String = ""): String {
        val lower = line.lowercase(Locale.US)
        val naming = listOf("merg", "move", "destination", "fixing", "metadata", "publish", "postprocess")
        val saving = naming.any { lower.contains(it) }
        val destination = if (type.isNotBlank()) {
            FileUtil.destinationBreadcrumb(context, type, container)
        } else ""
        // 68% is not "finishing up": while bytes are still moving the true statement is where they
        // are going, and only after the last byte does the file get saved there
        if (progress in 1..99 && !saving && destination.isNotBlank()) {
            return resources.getString(R.string.notification_downloading_to, destination)
        }
        if (destination.isNotBlank() && (saving || progress >= 100)) {
            return resources.getString(R.string.notification_saving_to, destination)
        }
        return resources.getString(R.string.notification_finishing)
    }

    /** A link is not a title: an item that has not been resolved yet carries its URL. */
    private fun displayTitle(title: String?): String {
        val raw = title.orEmpty().ifBlank { resources.getString(R.string.app_name) }
        if (!raw.startsWith("http://") && !raw.startsWith("https://")) return raw
        val last = raw.substringAfterLast('/').substringBeforeLast('.')
        return last.ifBlank { raw }
    }

    /**
     * The card the shade draws: ring on the left, the app's name, the item, one line of numbers,
     * and the percentage on the right. Everything on it is filled from one progress value.
     */
    private fun downloadCard(
        title: String?,
        detail: String,
        right: String?,
        ring: android.graphics.Bitmap
    ): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.notification_download_card)
        // The card is not given a width. Asking for the row's 377dp was measured on frames and the
        // platform clamped it to the 311.2dp slot the decorated template gives (docs/BUILD-NOTES.md),
        // so the card's fill was drawn 377dp wide and then clipped: its right corners came out
        // square, its end padding was thrown away, and the title's ellipsis landed on the cut edge.
        // match_parent is exactly that slot, so the rounded fill and the padding both survive.
        views.setImageViewBitmap(R.id.notif_ring, ring)
        // no label row: the decorated style draws the app's name above the card, and a second
        // copy inside it would read as two names for one app
        views.setTextViewText(R.id.notif_title, displayTitle(title))
        // The path is drawn at every text scale. It used to be hidden past a 1.5 font scale, which
        // cost exactly the people who set large text the one line that says where their file went.
        // At that size the line is the destination alone, cut at its end: the prefixed line cut at
        // its start and read "...ed to Movies/AK Grab", and a line that looks broken is worse than a
        // line without the two words that carry no information.
        val largeText = context.resources.configuration.fontScale >= LARGE_TEXT_SCALE
        if (largeText) {
            views.setTextViewText(R.id.notif_detail_plain, withoutPathPrefix(detail))
            views.setViewVisibility(R.id.notif_detail_plain, View.VISIBLE)
            views.setViewVisibility(R.id.notif_detail, View.GONE)
        } else {
            views.setTextViewText(R.id.notif_detail, detail)
            views.setViewVisibility(R.id.notif_detail, View.VISIBLE)
            views.setViewVisibility(R.id.notif_detail_plain, View.GONE)
        }
        if (right == null) {
            views.setViewVisibility(R.id.notif_right, View.GONE)
        } else {
            views.setViewVisibility(R.id.notif_right, View.VISIBLE)
            views.setTextViewText(R.id.notif_right, right)
            // the three dots and a percentage are not the same shape: the dots are a glyph that
            // needs to fill the number's box, so the preparing state draws them a size up
            views.setTextViewTextSize(
                R.id.notif_right,
                android.util.TypedValue.COMPLEX_UNIT_SP,
                if (right == resources.getString(R.string.notification_dots)) 16.5f else 13f
            )
        }
        applyShift(views, ring.hashCode())
        return views
    }

    /** The card's path line without the words in front of it, for the size that cannot fit them. */
    private fun withoutPathPrefix(detail: String): String {
        val prefix = context.resources.getString(R.string.download_saved_to, "")
        return if (prefix.isNotEmpty() && detail.startsWith(prefix)) detail.removePrefix(prefix).trimStart()
        else detail
    }

    private val LARGE_TEXT_SCALE = 1.5f

    private val akSmallIcon = R.drawable.ic_stat_ak

    /** The font scale at which the path stops being worth drawing in the collapsed row. */

    fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            //downloading worker notification
            var name: CharSequence = resources.getString(R.string.downloading)
            var description = "WorkManager Default Notification"
            val importance = NotificationManager.IMPORTANCE_LOW
            var channel = NotificationChannel(DOWNLOAD_WORKER_CHANNEL_ID, name, importance)
            channel.description = description
            channel.setSound(null, null)
            notificationManager.createNotificationChannel(channel)

            //gui downloads
            name = resources.getString(R.string.download_notification_channel_name)
            description = resources.getString(R.string.download_notification_channel_description)
            channel = NotificationChannel(DOWNLOAD_SERVICE_CHANNEL_ID, name, importance)
            channel.description = description
            notificationManager.createNotificationChannel(channel)

            //command downloads
            name = resources.getString(R.string.command_download_notification_channel_name)
            description =
                resources.getString(R.string.command_download_notification_channel_description)
            channel = NotificationChannel(COMMAND_DOWNLOAD_SERVICE_CHANNEL_ID, name, importance)
            channel.description = description
            notificationManager.createNotificationChannel(channel)

            //finished downloads
            name = resources.getString(R.string.finished_download_notification_channel_name)
            description =
                resources.getString(R.string.finished_download_notification_channel_description)
            // No system sound on this channel: the app plays its own stamp when a download finishes,
            // and a channel at IMPORTANCE_HIGH with a sound makes every finish two sounds at once. The
            // id changes with the behaviour because a channel's sound is fixed at creation - an
            // existing install would keep the old, noisy channel for ever otherwise.
            channel = NotificationChannel(DOWNLOAD_FINISHED_CHANNEL_ID, name, NotificationManager.IMPORTANCE_HIGH)
            channel.description = description
            channel.setSound(null, null)
            notificationManager.createNotificationChannel(channel)

            //errored downloads
            name = resources.getString(R.string.errored_downloads)
            description =
                resources.getString(R.string.errored_download_notification_channel_description)
            channel = NotificationChannel(DOWNLOAD_ERRORED_CHANNEL_ID, name, NotificationManager.IMPORTANCE_HIGH)
            channel.description = description
            notificationManager.createNotificationChannel(channel)

            //misc
            name = resources.getString(R.string.misc)
            description = ""
            channel = NotificationChannel(DOWNLOAD_MISC_CHANNEL_ID, name, NotificationManager.IMPORTANCE_HIGH)
            channel.description = description
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun getBuilder(channel: String) : NotificationCompat.Builder {
        when(channel) {
            DOWNLOAD_SERVICE_CHANNEL_ID -> { return downloadNotificationBuilder}
            COMMAND_DOWNLOAD_SERVICE_CHANNEL_ID -> { return commandDownloadNotificationBuilder }
            DOWNLOAD_FINISHED_CHANNEL_ID -> { return finishedDownloadNotificationBuilder }
            DOWNLOAD_WORKER_CHANNEL_ID -> { return workerNotificationBuilder }
            DOWNLOAD_ERRORED_CHANNEL_ID -> { return erroredDownloadNotificationBuilder }
            DOWNLOAD_MISC_CHANNEL_ID -> { return miscDownloadNotificationBuilder }
        }
        return downloadNotificationBuilder
    }

    fun createDefaultWorkerNotification() : Notification {
        val notificationBuilder = getBuilder(DOWNLOAD_WORKER_CHANNEL_ID)

        return notificationBuilder
            .setContentTitle(resources.getString(R.string.downloading))
            .setOngoing(true)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    android.R.drawable.stat_sys_download
                )
            )
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setGroup(DOWNLOAD_RUNNING_NOTIFICATION_ID.toString())
            .setGroupSummary(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }

    fun createObserveSourcesNotification(title: String) : Notification {
        val notificationBuilder = getBuilder(DOWNLOAD_WORKER_CHANNEL_ID)

        return notificationBuilder
            .setContentTitle(resources.getString(R.string.observe_sources))
            .setContentText(title)
            .setOngoing(true)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }

    fun createDownloadServiceNotification(
        pendingIntent: PendingIntent?,
        title: String?,
        group : Int = DOWNLOAD_RUNNING_NOTIFICATION_ID
    ): Notification {
        val notificationBuilder = getBuilder(DOWNLOAD_SERVICE_CHANNEL_ID)

        return notificationBuilder
            .setContentTitle(title)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    android.R.drawable.stat_sys_download
                )
            )
            .setContentText("")
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setProgress(PROGRESS_MAX, PROGRESS_CURR, true)
            .setContentIntent(pendingIntent)
            .setGroup(group.toString())
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }

    @SuppressLint("MissingPermission")
    fun createResumeDownload(itemID: Int, title: String?){
        val notificationBuilder = getBuilder(DOWNLOAD_SERVICE_CHANNEL_ID)

        notificationBuilder
            .setContentTitle(title)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()

        val intent = Intent(context, ResumeActivity::class.java)
        intent.putExtra("itemID", itemID)
        val resumeNotificationPendingIntent = PendingIntent.getActivity(
            context,
            itemID,
            intent,
            PendingIntent.FLAG_IMMUTABLE
        )

        notificationBuilder.addAction(0, resources.getString(R.string.resume), resumeNotificationPendingIntent)
        notificationManager.notify(DOWNLOAD_RESUME_NOTIFICATION_ID + itemID, notificationBuilder.build())
    }

    @SuppressLint("MissingPermission")
    fun createUpdatingItemNotification(channel: String){
        val notificationBuilder = getBuilder(channel)

        notificationBuilder
            .setContentTitle(resources.getString(R.string.updating_download_data))
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    android.R.drawable.stat_sys_download
                )
            )
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()
        notificationManager.notify(DOWNLOAD_UPDATING_NOTIFICATION_ID, notificationBuilder.build())
    }

    @SuppressLint("MissingPermission")
    fun createDownloadFinished(
        id: Long,
        title: String?,
        downloadType: DownloadType,
        filepath: List<String>?,
        res: Resources,
        container: String = ""
    ) {
        val notificationBuilder = getBuilder(DOWNLOAD_FINISHED_CHANNEL_ID)

        val iconType = when(downloadType){
            DownloadType.audio -> {
                R.drawable.ic_music
            }
            DownloadType.video -> {
                R.drawable.ic_video
            }
            DownloadType.command -> {
                R.drawable.ic_terminal
            }

            else -> R.drawable.ic_launcher_foreground_large
        }

        // finished: the ring is complete, and the text says where the file actually went, read
        // from the same destination the publish step used
        // one sound per finished download, and this is the one place every finished download passes
        AkSound.stamp(context)
        val destinationType = when (downloadType) {
            DownloadType.audio -> "audio"
            DownloadType.video -> "video"
            else -> "other"
        }
        val destination = FileUtil.displayDestination(context, destinationType, container)
        // The name that is actually on the disk, not the metadata the link carried: a TikTok link's
        // title is its caption - "4.2K views - 688 reactions | ...", "#foryoupage #viral" - and that
        // was what the card read out as the name of the download. The file that landed is the one
        // fact the notification is about, so its own name wins and the passed title is the fallback
        // for the case where no path came back.
        val landedName = filepath?.firstOrNull()?.let { path ->
            runCatching {
                val uri = Uri.parse(path)
                if (uri.scheme == "content") DocumentFile.fromSingleUri(context, uri)?.name
                else File(path).name
            }.getOrNull()
        }?.takeIf { it.isNotBlank() }
        val shownTitle = landedName ?: title
        val finishedViews = downloadCard(
            title = shownTitle,
            detail = res.getString(R.string.download_saved_to, destination),
            right = null,
            ring = NotificationCardArt.done(context)
        )
        // Tapping the body opens the app on the Library, where the file that just finished is. The
        // notification had no content intent at all, so a tap did nothing and the only way in was the
        // Open file action. MainActivity already answers ACTION_VIEW with destination=Downloads by
        // navigating to the history tab, from onCreate and from onNewIntent, and it is singleTask, so
        // this lands on the running instance rather than a second copy.
        val openLibraryIntent = Intent(context, com.ak.grab.MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            putExtra("destination", "Downloads")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val openLibraryPending: PendingIntent = PendingIntent.getActivity(
            context,
            id.toInt() + 7919,
            openLibraryIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        notificationBuilder
            .setContentIntent(openLibraryPending)
            .setContentTitle("${res.getString(R.string.downloaded)} $shownTitle")
            .setSmallIcon(akSmallIcon)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setGroupSummary(false)
            .setCustomContentView(finishedViews)
            // A decorated custom view with no big view has nothing to expand into: the shade drew the
            // card squeezed into the collapsed row, and no drag could open it, because there was no
            // second state to open. Both states carry the same card, so it opens to itself.
            .setCustomBigContentView(finishedViews)
            .setGroup(DOWNLOAD_FINISHED_NOTIFICATION_ID.toString())
            .setContentText(shownTitle)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()
        if (filepath != null){
            try{
                val uris = filepath.mapNotNull {
                    runCatching {
                        DocumentFile.fromSingleUri(context, Uri.parse(it)).run{
                            if (this?.exists() == true){
                                this.uri
                            }else if (File(it).exists()){
                                FileProvider.getUriForFile(context, context.packageName + ".fileprovider",
                                    File(it))
                            }else null
                        }
                    }.getOrNull()
                }

                val openFileIntent = Intent()
                val shareFileIntent = Intent()

                if (uris.isNotEmpty()){
                    openFileIntent.apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        action = Intent.ACTION_VIEW
                        data = uris.first()
                    }

                    shareFileIntent.apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        action = Intent.ACTION_SEND_MULTIPLE
                        putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
                        type = if (uris.size == 1) uris[0].let { context.contentResolver.getType(it) } ?: "media/*" else "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                }

                val openNotificationPendingIntent: PendingIntent = TaskStackBuilder.create(context).run {
                    addNextIntentWithParentStack(openFileIntent)
                    getPendingIntent(id.toInt(),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                }

                //share intent
                val shareNotificationPendingIntent: PendingIntent = PendingIntent.getActivity(
                    context,
                    id.toInt(),
                    Intent.createChooser(shareFileIntent, res.getString(R.string.share)),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )

                // The actions live inside the card now, in a row we draw: the system's row for a
                // decorated custom view packs both buttons to the left with no divider, which is
                // what "Open file  Share" with a gap to the right was. Equal halves, centred
                // labels and one thin divider are ours, so they look the same on every phone.
                finishedViews.setViewVisibility(R.id.notif_actions, View.VISIBLE)
                finishedViews.setOnClickPendingIntent(R.id.notif_action_open, openNotificationPendingIntent)
                finishedViews.setOnClickPendingIntent(R.id.notif_action_share, shareNotificationPendingIntent)
                notificationBuilder.setCustomContentView(finishedViews)
                notificationBuilder.setCustomBigContentView(finishedViews)
            }catch (_: Exception){}
        }
        notificationManager.notify(DOWNLOAD_FINISHED_NOTIFICATION_ID + id.toInt(), notificationBuilder.build())

        if (
            !notificationManager.activeNotifications.any { it.id == DOWNLOAD_FINISHED_NOTIFICATION_ID }
            && Build.VERSION.SDK_INT > 24
            && isNotificationChannelEnabled(DOWNLOAD_FINISHED_CHANNEL_ID)
        ) {
            //make summary notification
            val summaryNotification = getBuilder(DOWNLOAD_WORKER_CHANNEL_ID)
                .setContentIntent(openLibraryPending)
                .setSmallIcon(akSmallIcon)
                .setLargeIcon(akRingIcon(100))
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setGroup(DOWNLOAD_FINISHED_NOTIFICATION_ID.toString())
                .setGroupSummary(true)
                .build()
            notificationManager.notify(DOWNLOAD_FINISHED_NOTIFICATION_ID, summaryNotification)
        }
    }

    @SuppressLint("MissingPermission")
    fun createDownloadErrored(
        id: Long,
        title: String?,
        error: String?,
        logID: Long?,
        res: Resources
    ) {
        val notificationBuilder = getBuilder(DOWNLOAD_ERRORED_CHANNEL_ID)

        val bundle = Bundle()
        if (logID != null){
            bundle.putLong("logID", logID)
        }

        val errorPendingIntent = NavDeepLinkBuilder(context)
            .setGraph(R.navigation.nav_graph)
            .setDestination(R.id.downloadLogFragment)
            .setArguments(bundle)
            .createPendingIntent()

        val intent = Intent(context, MainActivity::class.java)
        intent.setAction(Intent.ACTION_VIEW)
        intent.putExtra("destination", "Queue")
        intent.putExtra("tab", "error")
        val errorTabPendingIntent = PendingIntent.getActivity(
            context,
            Random.nextInt(),
            intent,
            PendingIntent.FLAG_IMMUTABLE
        )

        val intent2 = Intent(context, MainActivity::class.java)
        intent2.setAction(Intent.ACTION_VIEW)
        intent2.putExtra("reconfigure", id)
        intent2.putExtra("tab", "error")
        intent2.putExtra("destination", "Queue")
        val reconfigurePendingItent = PendingIntent.getActivity(
            context,
            Random.nextInt(),
            intent2,
            PendingIntent.FLAG_IMMUTABLE
        )

        notificationBuilder
            .setContentTitle("${res.getString(R.string.failed_download)}: $title")
            .setContentText(error)
            .setSmallIcon(R.drawable.baseline_error_24)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    res,
                    R.drawable.baseline_error_24
                )
            )
            .setGroup(DOWNLOAD_ERRORED_NOTIFICATION_ID.toString())
            .setContentIntent(errorTabPendingIntent)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()

        notificationBuilder.addAction(0, res.getString(R.string.configure_download), reconfigurePendingItent)
        if (logID != null){
            notificationBuilder.addAction(0, res.getString(R.string.logs), errorPendingIntent)
        }
        // the same place the stamp fires for a finish: one path every errored download passes
        AkSound.error(context)
        notificationManager.notify(DOWNLOAD_ERRORED_NOTIFICATION_ID + id.toInt(), notificationBuilder.build())

        if (
            !notificationManager.activeNotifications.any { it.id == DOWNLOAD_ERRORED_NOTIFICATION_ID }
            && Build.VERSION.SDK_INT > 24
            && isNotificationChannelEnabled(DOWNLOAD_ERRORED_CHANNEL_ID)
        ) {
            //make summary notification
            val summaryNotification = getBuilder(DOWNLOAD_WORKER_CHANNEL_ID)
                .setSmallIcon(R.drawable.baseline_error_24)
                .setLargeIcon(BitmapFactory.decodeResource(
                    res,
                    R.drawable.baseline_error_24
                ))
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setGroup(DOWNLOAD_ERRORED_NOTIFICATION_ID.toString())
                .setGroupSummary(true)
                .build()
            notificationManager.notify(DOWNLOAD_ERRORED_NOTIFICATION_ID, summaryNotification)
        }

    }


    @SuppressLint("MissingPermission")
    fun notify(id: Int, notification: Notification){
        notificationManager.notify(id, notification)
    }

    fun shouldUpdateNotification(id: Int, progress: Int): Boolean {
        val now = System.currentTimeMillis()
        var allow = false

        lastNotifiedProgress.compute(id) { _, lastProgress ->
            if (progress == 0 || progress == 100) {
                allow = true
                lastNotifiedTime[id] = now

                return@compute progress
            }
            if (progress == lastProgress) {
                allow = false
                return@compute lastProgress
            }
            val lastTime = lastNotifiedTime[id] ?: 0L
            val minInterval = if (canPostPromotedNotifications) MIN_PROMOTED_UPDATE_INTERVAL_MS else MIN_UPDATE_INTERVAL_MS
            if (now - lastTime < minInterval) {
                allow = false
                return@compute lastProgress
            }
            allow = true
            lastNotifiedTime[id] = now
            progress
        }

        return allow
    }

    fun clearNotificationThrottleState(id: Int) {
        lastNotifiedProgress.remove(id)
        lastNotifiedTime.remove(id)
    }

    private val pauseIconPromoted by lazy { Icon.createWithResource(context, android.R.drawable.ic_media_pause) }
    private val cancelIconPromoted by lazy { Icon.createWithResource(context, android.R.drawable.ic_menu_close_clear_cancel) }

    @SuppressLint("MissingPermission")
    fun updateDownloadNotification(
        id: Int,
        desc: String,
        progressRaw: Int,
        queue: Int,
        title: String?,
        channel : String,
        type: String = "",
        container: String = ""
    ) {
        var progress = 0
        if (progressRaw >= 0) {
            progress = progressRaw
        }
        if (!shouldUpdateNotification(id, progress)) return

        var contentText = ""
        if (queue > 1) contentText += """${queue - 1} ${resources.getString(R.string.items_left)}""" + "\n"
        contentText += desc.replace(bracketRegex, "")

        val pauseIntent = Intent(context, PauseDownloadNotificationReceiver::class.java)
        pauseIntent.putExtra("itemID", id)
        pauseIntent.putExtra("title", title)
        val pauseNotificationPendingIntent = PendingIntent.getBroadcast(
            context,
            id,
            pauseIntent,
            PendingIntent.FLAG_IMMUTABLE
        )

        val cancelIntent = Intent(context, CancelDownloadNotificationReceiver::class.java)
        cancelIntent.putExtra("itemID", id)
        val cancelNotificationPendingIntent = PendingIntent.getBroadcast(
            context,
            id,
            cancelIntent,
            PendingIntent.FLAG_IMMUTABLE
        )

        try {
            // Two shapes, because the platform allows two different things. Up to API 35 the card
            // is the design and the shade draws it. On API 36 a fully custom notification is
            // replaced by the platform's template, so the card cannot be drawn there at all; the
            // style that carries progress, and the only one that can be promoted into the chip, is
            // ProgressStyle. Both are built here from the same numbers.
            val cardDetail = progressDetail(desc, progress, queue, type, container)
            val cardViews = if (progress <= 0) {
                downloadCard(
                    title = resources.getString(R.string.notification_preparing_title),
                    detail = resources.getString(R.string.notification_preparing_detail),
                    right = resources.getString(R.string.notification_dots),
                    ring = NotificationCardArt.preparing(context)
                )
            } else {
                downloadCard(
                    title = title,
                    detail = progressDetail(desc, progress, queue, type, container),
                    right = resources.getString(R.string.notification_percent, progress),
                    ring = NotificationCardArt.progress(context, progress)
                )
            }
            if (Build.VERSION.SDK_INT >= 36) {
                // The percentage in the status bar is a promoted ongoing notification: the progress
                // style, plus the two platform calls that put it in the chip. The short critical
                // text is the number itself, which is the only thing the chip has room for.
                // Android 16 replaces a fully custom notification with its own template, so the
                // card cannot be drawn there at all (two API 36 frames, promotion on and off, and
                // the targetSdk 36 rule: custom notifications get the standard template). What the
                // platform does allow, and what can be promoted into the status-bar chip, is
                // ProgressStyle. The design maps onto it as far as it goes: the file name is the
                // title, the save path is the text, the percentage is the tracker, and the accent
                // colour is the app's yellow.
                val progressStyle = Notification.ProgressStyle()
                    .setProgress(progress.coerceIn(0, 100))
                    .setProgressIndeterminate(progress <= 0)
                    .setStyledByProgress(true)
                    .addProgressSegment(
                        Notification.ProgressStyle.Segment(100)
                            .setColor(resources.getColor(R.color.ak_yellow, null))
                    )
                runCatching {
                    progressStyle.setProgressTrackerIcon(
                        android.graphics.drawable.Icon.createWithBitmap(
                            NotificationCardArt.progress(context, progress.coerceIn(0, 100))
                        )
                    )
                }
                val builder = Notification.Builder(context, channel)
                    .setSmallIcon(akSmallIcon)
                    .setContentTitle(displayTitle(title))
                    .setContentText(cardDetail)
                    .setStyle(progressStyle)
                    .setOngoing(true)
                    .setOnlyAlertOnce(true)
                    .setProgress(PROGRESS_MAX, progress, progress == 0 || progress == 100)
                    .addAction(
                        Notification.Action.Builder(
                            pauseIconPromoted,
                            context.getString(R.string.pause),
                            pauseNotificationPendingIntent
                        ).build()
                    )
                    .addAction(
                        Notification.Action.Builder(
                            cancelIconPromoted,
                            context.getString(R.string.cancel),
                            cancelNotificationPendingIntent
                        ).build()
                    )
                // The two calls that make it a promoted notification are newer than the compile
                // SDK's own stubs (setRequestPromotedOngoing is unresolved against SDK 36 here), so
                // they are made by name: if the platform has them the chip appears, and if it does
                // not the card is still posted exactly as before. A build that will not compile is
                // worse than a chip that might not show.
                if (canPostPromotedNotifications) {
                    runCatching {
                        builder.javaClass
                            .getMethod("setRequestPromotedOngoing", Boolean::class.javaPrimitiveType)
                            .invoke(builder, true)
                    }
                }
                if (canPostPromotedNotifications && progress in 1..99) {
                    runCatching {
                        builder.javaClass
                            .getMethod("setShortCriticalText", CharSequence::class.java)
                            .invoke(builder, "$progress%")
                    }
                }
                notificationManager.notify(id, builder.build())
            } else {
                val notificationBuilder = getBuilder(channel)
                notificationBuilder.setContentTitle(title)
                    // Android 12 and up draws its own standard template for an app that targets S+
                    // unless the notification declares a style that carries a custom view, so the
                    // card is ignored without this. With it, the shade honours the view and draws
                    // the app-name header above it, which is the render's "AK GRAB" line.
                    .setStyle(NotificationCompat.DecoratedCustomViewStyle())
                    // the builders are shared per channel, and the finished notification's summary
                    // sets setGroupSummary(true) on the same one; left on, this card renders as a
                    // collapsed group header ("Downloading") instead of the card itself
                    .setGroupSummary(false)
                    .setCustomContentView(cardViews)
                    .setCustomBigContentView(cardViews)
                    .setGroup(DOWNLOAD_RUNNING_NOTIFICATION_ID.toString())
                    .clearActions()
                    .addAction(0, resources.getString(R.string.pause), pauseNotificationPendingIntent)
                    .addAction(0, resources.getString(R.string.cancel), cancelNotificationPendingIntent)
                notificationManager.notify(id, notificationBuilder.build())
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    @SuppressLint("MissingPermission")
    fun updateTerminalDownloadNotification(
        id: Int,
        desc: String,
        progress: Int,
        title: String?,
        channel : String,
        type: String = ""
    ) {

        val notificationBuilder = getBuilder(channel)
        var contentText = ""
        contentText += desc.replace("\\[.*?\\] ".toRegex(), "")

        val cancelIntent = Intent(context, CancelDownloadNotificationReceiver::class.java)
        cancelIntent.putExtra("itemID", id)
        val cancelNotificationPendingIntent = PendingIntent.getBroadcast(
            context,
            id,
            cancelIntent,
            PendingIntent.FLAG_IMMUTABLE
        )

        try {
            val views = if (progress <= 0) {
                downloadCard(
                    title = title,
                    detail = resources.getString(R.string.notification_preparing_detail),
                    right = resources.getString(R.string.notification_dots),
                    ring = NotificationCardArt.preparing(context)
                )
            } else {
                downloadCard(
                    title = title,
                    detail = progressDetail(desc, progress, 0, type),
                    right = resources.getString(R.string.notification_percent, progress),
                    ring = NotificationCardArt.progress(context, progress)
                )
            }
            notificationBuilder.setContentTitle(title)
                .setStyle(NotificationCompat.DecoratedCustomViewStyle())
                .setGroupSummary(false)
                .setCustomContentView(views)
                .setCustomBigContentView(views)
                .setGroup(DOWNLOAD_TERMINAL_RUNNING_NOTIFICATION_ID.toString())
                .clearActions()
                .addAction(0, resources.getString(R.string.cancel), cancelNotificationPendingIntent)
            notificationManager.notify(id, notificationBuilder.build())
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun cancelDownloadNotification(id: Int) {
        notificationManager.cancel(id)
    }

    fun cancelErroredNotification(id: Int) {
        notificationManager.cancel(DOWNLOAD_ERRORED_NOTIFICATION_ID + id)
    }

    fun createDeletingLeftoverDownloadsNotification() : Notification {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)

        return notificationBuilder
            .setContentTitle(resources.getString(R.string.cleanup_leftover_downloads))
            .setCategory(Notification.CATEGORY_EVENT)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setContentText("")
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }

    fun createMoveCacheFilesNotification(pendingIntent: PendingIntent?, downloadMiscChannelId: String): Notification {
        val notificationBuilder = getBuilder(downloadMiscChannelId)

        return notificationBuilder
            .setContentTitle(resources.getString(R.string.move_temporary_files))
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    android.R.drawable.stat_sys_download
                )
            )
            .setContentText("")
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setProgress(PROGRESS_MAX, PROGRESS_CURR, false)
            .setContentIntent(pendingIntent)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }


    @SuppressLint("MissingPermission")
    fun updateCacheMovingNotification(id: Int, progress: Int, totalFiles: Int) {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)
        val contentText = "${progress}/${totalFiles}"
        try {
            notificationBuilder.setProgress(100, progress, progress == 0)
                .setContentTitle(resources.getString(R.string.move_temporary_files))
                .setStyle(NotificationCompat.BigTextStyle().bigText(contentText))
            notificationManager.notify(id, notificationBuilder.build())
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun createYTDLUpdateNotification() : Notification{
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)
        notificationBuilder.setContentTitle("Updating YT-DLP...")
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_EVENT)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    android.R.drawable.stat_sys_download
                )
            )
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
        return notificationBuilder.build()
    }

    fun createFormatsUpdateNotification(): Notification {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)
        return notificationBuilder
            .setContentTitle(resources.getString(R.string.update_formats_background))
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    android.R.drawable.stat_sys_download
                )
            )
            .setContentText("")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setProgress(PROGRESS_MAX, PROGRESS_CURR, false)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }

    @SuppressLint("MissingPermission")
    fun updateFormatUpdateNotification(
        workID: Int,
        workTag: String,
        progress: Int,
        queue: Int,
    ) {

        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)
        val contentText = """${queue - progress} ${resources.getString(R.string.items_left)}"""


        val cancelIntent = Intent(context, CancelWorkReceiver::class.java)
        cancelIntent.putExtra("workTag", workTag)
        val cancelNotificationPendingIntent = PendingIntent.getBroadcast(
            context,
            workID,
            cancelIntent,
            PendingIntent.FLAG_IMMUTABLE
        )


        try {
            notificationBuilder.setProgress(queue, progress, progress == 0)
                .setContentTitle(resources.getString(R.string.update_formats_background))
                .setStyle(NotificationCompat.BigTextStyle().bigText(contentText))
                .clearActions()
                .addAction(0, resources.getString(R.string.cancel), cancelNotificationPendingIntent)
            notificationManager.notify(workID, notificationBuilder.build())
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }


    fun createDataUpdateNotification(): Notification {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)
        return notificationBuilder
            .setContentTitle(resources.getString(R.string.updating_download_data))
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setContentText("")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .clearActions()
            .build()
    }

    @SuppressLint("MissingPermission")
    fun updateDataUpdateNotification(
        workID: Int,
        workTag: String,
        progress: Int,
        queue: Int,
    ) {

        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)
        val contentText = """${queue - progress} ${resources.getString(R.string.items_left)}"""


        val cancelIntent = Intent(context, CancelWorkReceiver::class.java)
        cancelIntent.putExtra("workTag", workTag)
        val cancelNotificationPendingIntent = PendingIntent.getBroadcast(
            context,
            workID,
            cancelIntent,
            PendingIntent.FLAG_IMMUTABLE
        )


        try {
            notificationBuilder.setProgress(queue, progress, progress == 0)
                .setContentTitle(resources.getString(R.string.updating_download_data))
                .setStyle(NotificationCompat.BigTextStyle().bigText(contentText))
                .clearActions()
                .addAction(0, resources.getString(R.string.cancel), cancelNotificationPendingIntent)
            notificationManager.notify(workID, notificationBuilder.build())
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }


    @SuppressLint("MissingPermission")
    fun showFormatsUpdatedNotification(downloadIds: List<Long>) {
        val notificationBuilder = getBuilder(DOWNLOAD_FINISHED_CHANNEL_ID)

        val bundle = Bundle()
        bundle.putBoolean("showDownloadsWithUpdatedFormats", true)
        bundle.putLongArray("downloadIds", downloadIds.toLongArray())

        val openMultipleDownloads = NavDeepLinkBuilder(context)
            .setGraph(R.navigation.nav_graph)
            .setDestination(R.id.homeFragment)
            .setArguments(bundle)
            .createPendingIntent()

        notificationBuilder
            .setContentTitle(resources.getString(R.string.finished_download_notification_channel_name))
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setContentIntent(openMultipleDownloads)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()

        notificationManager.notify(FORMAT_UPDATING_FINISHED_NOTIFICATION_ID, notificationBuilder.build())
    }


    @SuppressLint("MissingPermission")
    fun showQueriesFinished() {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)

        val openMultipleDownloads = NavDeepLinkBuilder(context)
            .setGraph(R.navigation.nav_graph)
            .setDestination(R.id.homeFragment)
            .createPendingIntent()

        notificationBuilder
            .setContentTitle(resources.getString(R.string.all_queries_finished))
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setContentIntent(openMultipleDownloads)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()

        notificationManager.notify(QUERY_PROCESS_FINISHED_NOTIFICATION_ID, notificationBuilder.build())
    }

    @SuppressLint("MissingPermission")
    fun showNewAppUpdate(version: String) {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)

        val intent = NavDeepLinkBuilder(context)
            .setGraph(R.navigation.nav_graph)
            .setDestination(R.id.homeFragment)
            .createPendingIntent()

        notificationBuilder
            .setContentTitle(resources.getString(R.string.version_ready_to_download, version))
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setContentIntent(intent)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()

        notificationManager.notify(NEW_APP_UPDATE_NOTIFICATION_ID, notificationBuilder.build())
    }

    @SuppressLint("MissingPermission")
    fun showNewPackageUpdate(packageName: String, version: String) {
        val notificationBuilder = getBuilder(DOWNLOAD_MISC_CHANNEL_ID)

        val intent = NavDeepLinkBuilder(context)
            .setGraph(R.navigation.nav_graph)
            .setDestination(R.id.homeFragment)
            .createPendingIntent()

        notificationBuilder
            .setContentTitle(resources.getString(R.string.package_version_ready_to_download, packageName, version))
            .setSmallIcon(akSmallIcon)
            .setLargeIcon(
                BitmapFactory.decodeResource(
                    resources,
                    R.drawable.ic_launcher_foreground_large
                )
            )
            .setContentIntent(intent)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .clearActions()

        notificationManager.notify(NEW_PACKAGE_UPDATE_NOTIFICATION_ID, notificationBuilder.build())
    }

    private fun isNotificationChannelEnabled(channelId: String?): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (!TextUtils.isEmpty(channelId)) {
                val manager =
                    context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val channel = manager.getNotificationChannel(channelId)
                return channel.importance != NotificationManager.IMPORTANCE_NONE
            }
            return false
        } else {
            return NotificationManagerCompat.from(context).areNotificationsEnabled()
        }
    }

    companion object {
        const val DOWNLOAD_SERVICE_CHANNEL_ID = "1"
        const val COMMAND_DOWNLOAD_SERVICE_CHANNEL_ID = "2"
        // "3" carried the system sound; "3b" is the same channel with the sound taken off, so every
        // install picks the new one up instead of keeping the old channel's sound for ever
        const val DOWNLOAD_FINISHED_CHANNEL_ID = "3b"
        const val DOWNLOAD_WORKER_CHANNEL_ID = "5"
        const val DOWNLOAD_MISC_CHANNEL_ID = "4"
        const val DOWNLOAD_ERRORED_CHANNEL_ID = "6"

        const val DOWNLOAD_FINISHED_NOTIFICATION_ID =           30000
        const val DOWNLOAD_RESUME_NOTIFICATION_ID =             40000
        const val DOWNLOAD_UPDATING_NOTIFICATION_ID =           50000
        const val DOWNLOAD_ERRORED_NOTIFICATION_ID =            60000
        const val FORMAT_UPDATING_FINISHED_NOTIFICATION_ID =    70000
        const val QUERY_PROCESS_FINISHED_NOTIFICATION_ID =      80000
        const val DOWNLOAD_RUNNING_NOTIFICATION_ID =            90000
        const val DOWNLOAD_TERMINAL_RUNNING_NOTIFICATION_ID =   99000
        const val NEW_APP_UPDATE_NOTIFICATION_ID =              99900
        const val NEW_PACKAGE_UPDATE_NOTIFICATION_ID =          99990

        private const val PROGRESS_MAX = 100
        private const val PROGRESS_CURR = 0

        private val bracketRegex = "\\[.*?\\] ".toRegex()
        // Per-notification throttle state
        private val lastNotifiedProgress = java.util.concurrent.ConcurrentHashMap<Int, Int>()
        private val lastNotifiedTime = java.util.concurrent.ConcurrentHashMap<Int, Long>()
        // Minimum time between updates for the same notification id (ms)
        private const val MIN_UPDATE_INTERVAL_MS = 350L
        private const val MIN_PROMOTED_UPDATE_INTERVAL_MS = 1000L
    }
}