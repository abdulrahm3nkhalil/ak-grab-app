package com.ak.grab.util

import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Log
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import androidx.documentfile.provider.DocumentFile
import androidx.preference.PreferenceManager
import com.anggrayudi.storage.callback.FileCallback
import com.anggrayudi.storage.callback.FolderCallback
import com.anggrayudi.storage.file.copyFolderTo
import com.anggrayudi.storage.file.getAbsolutePath
import com.anggrayudi.storage.file.moveFileTo
import com.ak.grab.App
import com.ak.grab.R
import com.ak.grab.core.models.YTDLRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.internal.closeQuietly
import java.io.File
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.util.Locale
import kotlin.io.path.absolutePathString
import kotlin.math.log10
import kotlin.math.pow


object FileUtil {

    fun deleteFile(path: String){
        runCatching {
            if (!File(path).delete()){
                DocumentFile.fromSingleUri(App.instance, Uri.parse(path))?.delete()
            }
            deleteFileFromMediaStore(path)
        }
    }

    private fun deleteFileFromMediaStore(path: String) {
        val contentResolver = App.instance.contentResolver
        val file = File(path)
        val uri = MediaStore.Files.getContentUri("external")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Query by DATA first to find the exact MediaStore row ID, then delete by ID
            val projection = arrayOf(MediaStore.MediaColumns._ID)
            val selection = MediaStore.MediaColumns.DATA + " =?"
            val selectionArgs = arrayOf(file.absolutePath)

            val rowUri = contentResolver.query(uri, projection, selection, selectionArgs, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val id = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID))
                        ContentUris.withAppendedId(uri, id)
                    } else null
                }

            if (rowUri != null) {
                contentResolver.delete(rowUri, null, null)
            }
        } else {
            // Pre-Q: DATA column is reliable
            val selection = MediaStore.MediaColumns.DATA + " =?"
            val selectionArgs = arrayOf(file.absolutePath)
            contentResolver.delete(uri, selection, selectionArgs)
        }
    }

    suspend fun checkExists(path: String): Boolean = withContext(Dispatchers.IO) {
        exists(path)
    }

    fun exists(path: String) : Boolean {
        if (path.isEmpty()) return false
        if (path.startsWith("content://"))
            return runCatching { DocumentFile.fromSingleUri(App.instance, path.toUri())?.exists() == true }.getOrDefault(false)
        return File(path).exists()
    }

    /** A display name for either a real file or a MediaStore item. */
    fun fileName(path: String) : String {
        if (path.isEmpty()) return ""
        if (path.startsWith("content://")) {
            runCatching {
                App.instance.contentResolver.query(
                    path.toUri(), arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) return cursor.getString(0) ?: ""
                }
            }
        }
        return File(path).name
    }

    /** Size in bytes for either a real file or a MediaStore item. */
    fun length(path: String) : Long {
        if (path.isEmpty()) return 0L
        if (path.startsWith("content://")) {
            runCatching {
                App.instance.contentResolver.query(
                    path.toUri(), arrayOf(MediaStore.MediaColumns.SIZE), null, null, null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) return cursor.getLong(0)
                }
            }
            return 0L
        }
        return runCatching { File(path).length() }.getOrDefault(0L)
    }

    /** Duration in seconds for either a real file or a MediaStore item. */
    fun mediaDuration(context: Context, path: String) : Int {
        if (!exists(path)) return 0
        return runCatching {
            val retriever = android.media.MediaMetadataRetriever()
            val uri = if (path.startsWith("content://")) path.toUri() else Uri.fromFile(File(path))
            retriever.setDataSource(context, uri)
            val duration = retriever.extractMetadata(
                android.media.MediaMetadataRetriever.METADATA_KEY_DURATION
            )
            retriever.release()
            duration?.toIntOrNull()?.div(1000) ?: 0
        }.getOrElse { 0 }
    }

    fun formatPath(path: String) : String {
        var dataValue = path
        if (dataValue.startsWith("/storage/")) return dataValue
        dataValue = dataValue.replace("content://com.android.externalstorage.documents/tree/", "")
        dataValue = dataValue.replace("raw:/storage/", "")
        dataValue = dataValue.replace("^/document/".toRegex(), "")
        dataValue = dataValue.replace("^primary:".toRegex(), "primary/")
        dataValue = dataValue.replace("%3A".toRegex(), "/")
        try {
            dataValue = URLDecoder.decode(dataValue, StandardCharsets.UTF_8.name())
        } catch (ignored: Exception) {
        }
        val pieces = dataValue.split("/").toTypedArray()
        val formattedPath = StringBuilder("/storage/")
        if (pieces[0] == "primary"){
            formattedPath.append("emulated/${android.os.Binder.getCallingUserHandle().hashCode()}/")
        }else{
            formattedPath.append(pieces[0]).append("/")
        }
        pieces.forEachIndexed { i, it ->
            if (i > 0 && it.isNotEmpty()){
                formattedPath.append(it).append("/")
            }
        }
        return formattedPath.toString()
    }


    private val SKIP_REGEX = "(^config.*.\\.txt$)|(rList)|(.*.part-Frag.*)|(.*.live_chat)|(.*.ytdl)".toRegex()
    fun isForeignProvider(destDir: String): Boolean {
        if (!destDir.startsWith("content://")) return false
        return destDir.toUri().authority != "com.android.externalstorage.documents"
    }

    private suspend fun moveToProvider(
        originDir: File, context: Context, destDir: String,
        keepCache: Boolean, progress: (p: Int) -> Unit
    ): List<String> = withContext(Dispatchers.IO) {
        val root = DocumentFile.fromTreeUri(context, destDir.toUri())
            ?: throw java.io.IOException("Cannot open destination folder")

        val files = originDir.walkTopDown()
            .filter { it.isFile && it.length() > 0L && !it.name.matches(SKIP_REGEX) }
            .toList()
        val total = files.sumOf { it.length() }.coerceAtLeast(1L)
        var done = 0L
        var lastPct = -1
        val results = mutableListOf<String>()

        for (f in files) {
            // recreate subfolders
            var parent = root
            f.parentFile!!.relativeTo(originDir).path
                .split(File.separatorChar).filter { it.isNotEmpty() && it != "." }
                .forEach { name ->
                    parent = parent.findFile(name)?.takeIf { it.isDirectory }
                        ?: parent.createDirectory(name)
                                ?: throw java.io.IOException("Cannot create folder $name")
                }

            // unique name
            var name = f.name
            var counter = 1
            while (parent.findFile(name) != null) {
                name = "${f.nameWithoutExtension} ($counter)" +
                        (if (f.extension.isNotEmpty()) ".${f.extension}" else "")
                counter++
            }

            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(f.extension.lowercase())
                ?: "application/octet-stream"
            val target = parent.createFile(mime, name)
                ?: throw java.io.IOException("Cannot create $name on destination")

            try {
                context.contentResolver.openOutputStream(target.uri, "w")!!.use { out ->
                    f.inputStream().use { input ->
                        val buf = ByteArray(64 * 1024)
                        var n: Int
                        while (input.read(buf).also { n = it } >= 0) {
                            out.write(buf, 0, n)
                            done += n
                            val pct = (done * 100 / total).toInt()
                            if (pct != lastPct) { lastPct = pct; progress(pct) }
                        }
                    }
                    out.flush()
                }
            } catch (e: Exception) {
                target.delete()          // don't leave a partial file
                throw e
            }

            f.delete()
            results.add(target.uri.toString())
        }

        if (!keepCache) originDir.deleteRecursively()
        results
    }

    @Throws(Exception::class)
     suspend fun moveFile(originDir: File, context: Context, destDir: String, keepCache: Boolean, progress: (p: Int) -> Unit) : List<String> {
        if (isForeignProvider(destDir)) {
            return moveToProvider(originDir, context, destDir, keepCache, progress)
        }
        return withContext(Dispatchers.Main){
            val fileList = mutableListOf<String>()
            val dir = File(formatPath(destDir))
            if (!dir.exists()) dir.mkdirs()
            // Under scoped storage the app cannot write a public folder like Movies/AK Grab directly:
            // mkdirs fails, canWrite is false, and the copy below falls through to DocumentsContract
            // with a filesystem path - which throws "Unknown authority", kills the worker before the
            // publish step, and leaves the row marked Error with the file still in the app's folder.
            // The files stay where the engine wrote them and MediaStore publishes them from there.
            if (!dir.canWrite()) {
                val staged = originDir.walk()
                    .filter { it.isFile && it.length() > 0L }
                    .map { it.absolutePath }
                    .toList()
                android.util.Log.i("AKMOVE", "dest=$destDir notWritable=true staged=${staged.size}")
                return@withContext staged
            }
            originDir.walk().forEach {
                if (it.isDirectory && it.absolutePath == originDir.absolutePath) return@forEach
                // assigned in the copy callback's onCompleted below and read on the next line there;
                // the review called it unused and it is not
                var destFile: DocumentFile
                try {
                    if (
                        it.name.matches("(^config.*.\\.txt\$)|(rList)|(.*.part-Frag.*)|(.*.live_chat)|(.*.ytdl)".toRegex())
                        || it.length() == 0L
                        ){
                        return@forEach
                    }

                    runCatching {
                        if (File(formatPath(destDir)).canWrite()){
                            val files = it.listFiles()?.filter { fil -> !fil.isDirectory }?.toTypedArray() ?: arrayOf(it)
                            for (ff in files){
                                val newFile =  File(dir.absolutePath + "/${ff.absolutePath.removePrefix(originDir.absolutePath)}")
                                runCatching {
                                    newFile.parentFile?.mkdirs()
                                }
                                if (Build.VERSION.SDK_INT >= 26 ) {
                                    var newFileName = newFile.absolutePath
                                    var counter = 1
                                    while (Files.exists(File(newFileName).toPath())) {
                                        // If the file already exists in the destination directory, add a number to differentiate it
                                        newFileName = newFile.absolutePath.replace(newFile.nameWithoutExtension, newFile.nameWithoutExtension+" ($counter)")
                                        counter++
                                    }

                                    fileList.add(Files.move(
                                        ff.toPath(),
                                        File(newFileName).toPath(),
                                        StandardCopyOption.REPLACE_EXISTING
                                    ).absolutePathString())
                                    ff.delete()
                                    fileList.add(newFileName)
                                }else{
                                    var newFileName = newFile.absolutePath
                                    var counter = 1
                                    while (File(newFileName).exists()) {
                                        // If the file already exists in the destination directory, add a number to differentiate it
                                        newFileName = newFile.absolutePath.replace(newFile.nameWithoutExtension, newFile.nameWithoutExtension+" ($counter)")
                                        counter++
                                    }

                                    ff.copyTo(File(newFileName),false)
                                    ff.delete()
                                    fileList.add(newFileName)
                                }
                            }
                            return@forEach
                        }
                    }

                    val curr = DocumentFile.fromFile(it)
                    // A content:// tree is a tree URI; a filesystem path is not, and Uri.parse on one
                    // gives a scheme-less URI that DocumentsContract rejects with "Invalid URI:
                    // /storage/.../staging/video". That is what the gif download hit: the copy fell
                    // through to this branch, the destination was a plain directory, and the throw was
                    // swallowed by the catch below, so the file list came back empty and the publish
                    // had nothing to publish.
                    val dst = if (destDir.startsWith("content://")) {
                        DocumentFile.fromTreeUri(context, destDir.toUri())
                    } else {
                        DocumentFile.fromFile(File(formatPath(destDir)))
                    }

                    if (it.isDirectory){
                        withContext(Dispatchers.IO){
                            curr.copyFolderTo(context, dst!!, skipEmptyFiles = false, callback = object : FolderCallback() {
                                override fun onStart(folder: DocumentFile, totalFilesToCopy: Int, workerThread: Thread): Long {
                                    return 500 // update progress every half second
                                }

                                override fun onParentConflict(destinationFolder: DocumentFile, action: ParentFolderConflictAction, canMerge: Boolean) {
                                    if (canMerge){
                                        action.confirmResolution(ConflictResolution.MERGE)
                                    }else{
                                        action.confirmResolution(ConflictResolution.CREATE_NEW)
                                    }
                                }

                                override fun onReport(report: Report) {
                                    progress(report.progress.toInt())
                                }

                                override fun onCompleted(result: Result) {
                                    fileList.addAll(result.folder.listFiles().map { f -> f.getAbsolutePath(context) })
                                    it.deleteRecursively()
                                }

                                override fun onFailed(errorCode: ErrorCode) {
                                    //if its usb?
                                    runCatching {
                                        it.walkTopDown().forEach { f ->
                                            if (f.isDirectory) return@forEach
                                            val destUri = moveFileInputStream(f, context, dst) ?: return@forEach
                                            fileList.add(DocumentFile.fromSingleUri(context, destUri)!!.getAbsolutePath(context))
                                        }

                                        it.deleteRecursively()
                                    }
                                    super.onFailed(errorCode)
                                }

                            })
                        }
                    }else{
                        withContext(Dispatchers.IO){
                            curr.moveFileTo(context, dst!!, callback = object : FileCallback() {
                                override fun onFailed(errorCode: ErrorCode) {
                                    //if its usb?
                                    runCatching {
                                        val destUri = moveFileInputStream(it, context, dst) ?: return
                                        fileList.add(DocumentFile.fromSingleUri(context, destUri)!!.getAbsolutePath(context))
                                        it.delete()
                                    }
                                    super.onFailed(errorCode)
                                }

                                override fun onConflict(
                                    destinationFile: DocumentFile,
                                    action: FileConflictAction
                                ) {
                                    action.confirmResolution(ConflictResolution.CREATE_NEW)
                                }

                                override fun onStart(file: Any, workerThread: Thread): Long {
                                    return 500 // update progress every 1 second
                                }

                                override fun onReport(report: Report) {
                                    progress(report.progress.toInt())
                                }

                                override fun onCompleted(result: Any) {
                                    destFile = (result as DocumentFile)
                                    fileList.add(destFile.getAbsolutePath(context))
                                    it.delete()
                                    super.onCompleted(result)
                                }
                            })
                        }
                    }
                }catch (e: Exception) {
                    // the destination is part of the message: without it this line reads as a mystery
                    // and the file that failed to move is not named
                    Log.e("error", "moveFile dest=$destDir file=${it.absolutePath} ${e.message}", e)
                }

            }
            if (!keepCache){
                originDir.deleteRecursively()
            }
            return@withContext scanMedia(fileList, context)
        }
    }

    private fun moveFileInputStream(it: File, context: Context, dst: DocumentFile) : Uri? {
        val mimeType = MimeTypeMap.getSingleton().getMimeTypeFromExtension(it.extension) ?: "*/*"

        val destUri = DocumentsContract.createDocument(
            context.contentResolver,
            dst.uri,
            mimeType,
            it.name
        ) ?: return null

        val inputStream = it.inputStream()
        val outputStream =
            context.contentResolver.openOutputStream(destUri) ?: return null
        inputStream.copyTo(outputStream)
        inputStream.closeQuietly()
        outputStream.closeQuietly()

        return destUri
    }

    fun scanMedia(files: List<String>, context: Context) : List<String> {
        try {
            val paths = files.distinct().sortedByDescending { File(it).length() }
            runCatching {
                paths.forEach {
                    MediaScannerConnection.scanFile(context, arrayOf(it), null, null)
                }
            }
            return paths.sortedBy { File(it).lastModified() }
        }catch (e: Exception){
            e.printStackTrace()
        }

        return listOf()
    }

    fun getBackupPath(context: Context) : String {
        val preference = PreferenceManager.getDefaultSharedPreferences(context).getString("backup_path", "")
        val path = if (preference.isNullOrBlank()) {
            getDefaultApplicationPath() + "/Backups"
        }else {
            formatPath(preference)
        }
        return path
    }

    fun getCachePath(context: Context) : String {
        val preference = PreferenceManager.getDefaultSharedPreferences(context).getString("cache_path", "")
        if (!preference.isNullOrBlank()) {
            return formatPath(preference)
        }

        val externalPath = context.getExternalFilesDir(null)
        return if (externalPath == null){
            context.cacheDir.absolutePath + "/ytdlnis_cache/"
        }else{
            externalPath.absolutePath + "/ytdlnis_cache/"
        }
    }

    fun getCacheDownloadsPath(context: Context): String {
        return "${getCachePath(context)}dl"
    }

    fun getCacheYTDLPPath(context: Context) : String {
        return "${getCachePath(context)}yt-dlp"
    }

    fun getInfoJsonPath(context: Context) : String {
        return "${getCachePath(context)}infojsons"
    }

    fun deleteConfigFiles(request: YTDLRequest) {
        runCatching {
            request.getArguments("--config")?.forEach {
                if (it != null) File(it).delete()
            }
            request.getArguments("--config-locations")?.forEach {
                if (it != null) File(it).delete()
            }
            request.getArguments("-o")?.firstOrNull { it?.startsWith("infojson:") == true }?.apply {
                File(this.removePrefix("infojson:")).delete()
            }
        }
    }

    // --- where the engine writes -------------------------------------------------------------
    // Always app-scoped, always writable, no permission on any Android version. Finished files
    // are published into MediaStore from here and the staged copy is deleted, so a download
    // exists exactly once.

    fun getStagingPath(type: String) : String {
        return "${getDefaultApplicationPath()}/staging/$type"
    }

    fun getDefaultAudioPath() : String = getStagingPath("audio")

    fun getDefaultVideoPath() : String = getStagingPath("video")

    fun getDefaultCommandPath() : String = getStagingPath("other")

    // --- where a finished download lands -----------------------------------------------------

    const val DEFAULT_VIDEO_DESTINATION = "Movies/AK Grab"
    const val DEFAULT_AUDIO_DESTINATION = "Music/AK Grab"
    const val DEFAULT_OTHER_DESTINATION = "Download/AK Grab"

    private fun destinationKey(type: String) : String = when (type) {
        "audio" -> "music_path"
        "video" -> "video_path"
        else -> "command_path"
    }

    private fun defaultDestination(type: String) : String = when (type) {
        "audio" -> DEFAULT_AUDIO_DESTINATION
        "video" -> DEFAULT_VIDEO_DESTINATION
        else -> DEFAULT_OTHER_DESTINATION
    }

    /**
     * The MediaStore RELATIVE_PATH a download of this type is published to. Stored in the same
     * preference keys the folder screen used before, now holding a relative folder instead of an
     * absolute path, because a relative folder needs no permission and no folder picker.
     */
    fun getDestination(context: Context, type: String) : String {
        val stored = PreferenceManager.getDefaultSharedPreferences(context)
            .getString(destinationKey(type), "").orEmpty()
        return sanitizeDestination(stored, defaultDestination(type))
    }

    /**
     * Where a download of this container really lands. A gif is an image and MediaStore only allows
     * an image under DCIM or Pictures, so a gif goes to Pictures whatever folder was chosen for
     * video - and everything that names the destination has to name this one, or the app tells the
     * person a folder the file is not in.
     */
    fun effectiveDestination(context: Context, type: String, container: String): String {
        val chosen = getDestination(context, type)
        if (!container.equals("gif", true)) return chosen
        val name = chosen.split("/").lastOrNull { it.isNotBlank() } ?: return chosen
        return "Pictures/$name"
    }

    /** The destination as the design writes it: "Movies / AK Grab", not "Movies/AK Grab". */
    fun destinationBreadcrumb(context: Context, type: String, container: String = ""): String =
        effectiveDestination(context, type, container)
            .split("/").filter { it.isNotBlank() }.joinToString(" / ")

    fun setDestination(context: Context, type: String, value: String) {
        PreferenceManager.getDefaultSharedPreferences(context).edit()
            .putString(destinationKey(type), sanitizeDestination(value, defaultDestination(type)))
            .apply()
    }

    /** Turns whatever is stored into a usable relative folder, never throwing away a good one. */
    fun sanitizeDestination(value: String, fallback: String) : String {
        var v = value.trim()
        if (v.isEmpty()) return fallback
        // an absolute path from an older build or a restored backup: keep the part inside shared
        // storage, which is what MediaStore calls a relative path
        listOf("/storage/emulated/0/", "/sdcard/", "/storage/self/primary/").forEach { prefix ->
            if (v.startsWith(prefix)) v = v.removePrefix(prefix)
        }
        v = v.trim('/')
        if (v.isEmpty() || v.startsWith("content://") || v.contains("..")) return fallback
        val top = v.substringBefore('/')
        val allowed = listOf(
            Environment.DIRECTORY_DOWNLOADS, Environment.DIRECTORY_MOVIES, Environment.DIRECTORY_MUSIC,
            Environment.DIRECTORY_DCIM, Environment.DIRECTORY_PICTURES, Environment.DIRECTORY_PODCASTS,
            Environment.DIRECTORY_DOCUMENTS, Environment.DIRECTORY_ALARMS, Environment.DIRECTORY_RINGTONES
        )
        return if (allowed.any { it.equals(top, ignoreCase = true) }) v else fallback
    }

    /**
     * How a destination is shown to a person: the phone's own folder name, not a raw path. The
     * container decides which folder it really is - a gif goes to Pictures - so the line a person
     * reads and the folder the file is in cannot disagree.
     */
    fun displayDestination(context: Context, type: String, container: String = "") : String {
        val relative = effectiveDestination(context, type, container)
        val top = relative.substringBefore('/')
        val rest = relative.substringAfter('/', "")
        val shown = when (top.lowercase()) {
            Environment.DIRECTORY_DOWNLOADS.lowercase() -> "Downloads"
            Environment.DIRECTORY_MOVIES.lowercase() -> "Movies"
            Environment.DIRECTORY_MUSIC.lowercase() -> "Music"
            Environment.DIRECTORY_DCIM.lowercase() -> "DCIM"
            Environment.DIRECTORY_PICTURES.lowercase() -> "Pictures"
            Environment.DIRECTORY_PODCASTS.lowercase() -> "Podcasts"
            Environment.DIRECTORY_DOCUMENTS.lowercase() -> "Documents"
            else -> top
        }
        val line = if (rest.isEmpty()) shown else "$shown/$rest"
        android.util.Log.i("AKNOTIF", "dest=$line container=$container type=$type")
        return line
    }

    fun getDefaultApksPath() : String {
        return "${getDefaultApplicationPath()}/Apks"
    }

    fun getDefaultTerminalPath() : String {
        return "${getDefaultApplicationPath()}/Terminal"
    }

    fun getDefaultApplicationPath() : String {
        // app-scoped on purpose: this folder is writable on every Android version with no
        // permission at all. Files are published into MediaStore afterwards so they still show
        // up in the gallery and the Files app.
        val ctx = App.instance
        val root = ctx.getExternalFilesDir(null) ?: ctx.filesDir
        return File(root, "AK Grab").absolutePath
    }

    /**
     * Publish finished files into MediaStore and delete the staged original, so the MediaStore
     * item is the only copy and the only source of truth. Returns the location to remember for
     * each file: a content:// URI when it was published, the staged path when it could not be
     * (Android 9 and below, where a MediaStore write needs the storage permission).
     */
    fun publishToMediaStore(files: List<String>, context: Context, relativeDir: String) : List<String> {
        val result = mutableListOf<String>()
        files.distinct().forEach { path ->
            if (path.isBlank()) return@forEach
            if (path.startsWith("content://")) {
                result.add(path)
                return@forEach
            }
            val file = File(path)
            if (!file.exists() || !file.isFile || file.length() == 0L) return@forEach
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                // before Android 10 MediaStore needs WRITE_EXTERNAL_STORAGE. With the permission the
                // file is written into the folder the person chose and scanned, so it appears in the
                // gallery like every other download; without it the file stays in the app folder
                // rather than vanishing, which is the old behaviour kept as the fallback.
                val direct = if (hasLegacyWritePermission(context)) {
                    publishDirect(file, relativeDir, context)
                } else null
                result.add(direct ?: path)
                return@forEach
            }

            val mime = MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
            val collection = when {
                mime.startsWith("video/") -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                mime.startsWith("audio/") -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                mime.startsWith("image/") -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                else -> MediaStore.Downloads.EXTERNAL_CONTENT_URI
            }

            // An image may only be published under DCIM or Pictures: MediaStore refuses it
            // outright with "Primary directory Movies not allowed for .../images/media". A gif is
            // an image, so a gif headed for the video folder goes to Pictures instead of being
            // rejected - which is what left it in the app's staging area for ever.
            val targetDir = if (collection == MediaStore.Images.Media.EXTERNAL_CONTENT_URI &&
                !relativeDir.startsWith("Pictures") && !relativeDir.startsWith("DCIM")
            ) {
                val rewritten = relativeDir.replaceFirst(Regex("^(Movies|Download|Music|Documents)/?"), "Pictures/")
                Log.i("FileUtil", "an image cannot live under $relativeDir; publishing it to $rewritten")
                rewritten
            } else relativeDir

            val uri = runCatching {
                val values = android.content.ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, targetDir)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val inserted = context.contentResolver.insert(collection, values)
                if (inserted == null) {
                    Log.w("FileUtil", "MediaStore refused $path")
                    return@runCatching null
                }
                // A copy that wrote nothing is not a copy. openOutputStream can answer null, and a
                // disk that fills mid-copy throws - both used to be treated as success, the staged
                // original was deleted, and what was left was a 0-byte item in Movies with no other
                // copy anywhere. The bytes that arrived are compared with the file's own length, and
                // a short or empty write deletes the MediaStore row and falls back.
                var written = 0L
                context.contentResolver.openOutputStream(inserted)?.use { out ->
                    file.inputStream().use { input ->
                        written = input.copyTo(out)
                    }
                }
                val expected = file.length()
                if (written != expected || expected == 0L) {
                    Log.w("FileUtil", "publish wrote $written of $expected bytes for $path; dropping the row")
                    runCatching { context.contentResolver.delete(inserted, null, null) }
                    return@runCatching null
                }
                context.contentResolver.update(inserted, android.content.ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }, null, null)
                inserted
            }.onFailure {
                Log.w("FileUtil", "MediaStore threw on $path (mime=$mime, dir=$relativeDir): ${it.message}")
            }.getOrNull()

            if (uri != null) {
                result.add(uri.toString())
                if (!file.delete()) Log.w("FileUtil", "staged copy of $path could not be deleted")
            } else {
                // MediaStore can refuse a file outright, and the one that bites is a gif: an image
                // mime may only live under DCIM or Pictures, so a gif headed for a video folder is
                // rejected and used to stay in the app's staging area for ever. The folder the
                // person chose wins: the file is written into it directly and scanned, so it shows
                // up in the gallery's Movies folder the way every other download does.
                result.add(publishDirect(file, relativeDir, context) ?: path)
            }
        }
        return result
    }

    /** Before Android 10 a MediaStore write needs the storage permission; it may not be granted. */
    private fun hasLegacyWritePermission(context: Context): Boolean = runCatching {
        context.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
    }.getOrDefault(false)

    /**
     * Writes [file] into the folder the person chose without going through MediaStore, then scans it
     * so the gallery lists it. Returns the new path, or null when the copy did not happen - and then
     * nothing was deleted and the caller keeps the staged path.
     *
     * The byte count is checked before the staged copy is removed, for the same reason the MediaStore
     * path checks it: a copy that wrote nothing must not be able to take the only copy with it.
     */
    private fun publishDirect(file: File, relativeDir: String, context: Context): String? = runCatching {
        val dir = File(formatPath(relativeDir))
        if (!dir.exists()) dir.mkdirs()
        var target = File(dir, file.name)
        var counter = 1
        while (target.exists()) {
            target = File(dir, "${file.nameWithoutExtension} ($counter).${file.extension}")
            counter++
        }
        file.copyTo(target, overwrite = false)
        if (target.length() != file.length()) {
            Log.w(
                "FileUtil",
                "direct publish of ${file.absolutePath} wrote ${target.length()} of ${file.length()} bytes; dropping the copy"
            )
            target.delete()
            return@runCatching null
        }
        file.delete()
        android.media.MediaScannerConnection.scanFile(
            context, arrayOf(target.absolutePath), null, null
        )
        Log.i("FileUtil", "published ${file.absolutePath} directly to ${target.absolutePath}")
        target.absolutePath
    }.onFailure {
        Log.w("FileUtil", "direct publish of ${file.absolutePath} failed too: ${it.message}")
    }.getOrNull()

    fun getDownloadArchivePath(context: Context) : String {
        var folder = PreferenceManager.getDefaultSharedPreferences(context).getString("download_archive_path", "")!!
        if (folder == "") {
            val externalPath = context.getExternalFilesDir(null)
            folder =  if (externalPath == null){
                context.cacheDir.absolutePath + File.separator
            }else{
                externalPath.absolutePath + File.separator
            }
        }
        return "${formatPath(folder)}download_archive.txt"
    }

    fun getBundledYTDLPPluginsPath(context: Context) : String {
        return File(context.filesDir, "yt_dlp_plugins").absolutePath
    }

    fun getCookieFile(context : Context, ignoreIfExists: Boolean = false,  path: (path: String) -> Unit){
        val cookiesFile = File(context.cacheDir, "cookies.txt")
        if (ignoreIfExists || cookiesFile.exists()){
            path(cookiesFile.absolutePath)
        }
    }

    fun convertFileSize(s: Long): String{
        if (s <= 1) return "?"
        val units = arrayOf("B", "kB", "MB", "GB", "TB")
        val digitGroups = (log10(s.toDouble()) / log10(1024.0)).toInt()
        val symbols = DecimalFormatSymbols(Locale.US)
        return "${DecimalFormat("#,##0.#", symbols).format(s / 1024.0.pow(digitGroups.toDouble()))} ${units[digitGroups]}"
    }


    fun openFileIntent(context: Context, downloadPath: String) {
        val uri = if (downloadPath.startsWith("content://")) downloadPath.toUri()
            else runCatching { FileProvider.getUriForFile(context, context.packageName + ".fileprovider", File(downloadPath)) }.getOrNull()

        if (uri == null){
            Toast.makeText(context, "Error opening file!", Toast.LENGTH_SHORT).show()
        }else{
            val ext = downloadPath.substring(downloadPath.lastIndexOf(".") + 1).lowercase()
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"

            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, mime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)

            runCatching {
                context.startActivity(intent)
            }.onFailure {
                Toast.makeText(context, it.message ?: "Error opening file!", Toast.LENGTH_SHORT).show()
            }
        }

    }

    fun shareFileIntent(context: Context, paths: List<String>){
        val uris : ArrayList<Uri> = arrayListOf()
        paths.runCatching {
            this.forEach {path ->
                val uri = DocumentFile.fromSingleUri(context, Uri.parse(path)).run{
                    if (this?.exists() == true){
                        this.uri
                    }else if (File(path).exists()){
                        FileProvider.getUriForFile(context, context.packageName + ".fileprovider",
                            File(path))
                    }else null
                }
                if (uri != null) uris.add(uri)
            }

        }

        if (uris.isEmpty()){
            Toast.makeText(context, "Error sharing files!", Toast.LENGTH_SHORT).show()
        }else{
            Intent().apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                action = Intent.ACTION_SEND_MULTIPLE
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                type = if (uris.size == 1) uris[0].let { context.contentResolver.getType(it) } ?: "media/*" else "*/*"
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }.run{
                context.startActivity(Intent.createChooser(this, context.getString(R.string.share)))
            }
        }
    }


}